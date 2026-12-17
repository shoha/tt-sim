extends GutTest
## The Place tool on an enclosed map (docs/systems/rooms.md "Place on an enclosed map"), over a new
## dungeon map on the terrain core with its rock and seed room (AuthoringController.start_enclosed):
## the pointer's point is the hand's aim through the near wall (LightFloor.aim): the floor under the
## hand over a near stub or the ink cap, never the room's far side; the wall's foot over a far
## wall's face; calm as the hand walks across each wall; refused far out on the rock. A piece set on
## a floor stands at the floor's height; nothing is placed on rock; a click beside a scaled piece
## places; a placement undoes, redoes, saves and reopens. The pane offers the enclosed places only,
## the map's own leading with a piece picked, and a picked tile's closed group opens. On an open map
## the pointer's point, the hint row and the pane are as they were. Saved under DIR, removed after
## each test.

const DIR := "user://_moods-place_/"
const PATH := DIR + "place.ttmap"
## How close a height must be to the floor (m).
const TOLERANCE_M := 0.02
## The core library's dungeon.
const DUNGEON := "dungeon_summer_s1"
## The table camera's pitch at the home view (degrees).
const HOME_PITCH_DEG := 21.6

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


## The pointer's point for a hand at map point `hand` seen along the home view (a camera to the
## south-east looking down at HOME_PITCH_DEG): the seed room's east (x = 4) and south (z = 3.5)
## walls face the camera and stand as stubs, its west and north walls stand whole.
func _aim_home(mode: PlaceBrush, rig: TerraRig, hand: Vector3) -> Vector3:
	var pitch := deg_to_rad(HOME_PITCH_DEG)
	var dir := Vector3(-cos(pitch) * sqrt(0.5), -sin(pitch), -cos(pitch) * sqrt(0.5))
	var origin := rig.editor.to_world(hand - dir * 60.0)
	var ahead := rig.editor.to_world(hand + dir * 60.0)
	return rig.editor.to_map(mode.hit_surface(rig.editor, origin, ahead - origin, ahead))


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
	for i in 19:
		var at := _aim(mode, rig, Vector2(3.0 + 0.1 * i, 1.0))
		assert_false(mode.refused, "within the reach at x %.1f" % (3.0 + 0.1 * i))
		assert_almost_eq(at.y, base, TOLERANCE_M, "never up on the rock's top")
		assert_lte(at.x, 4.0 - LightFloor.INSET_M + 0.01, "clear of the wall")
		if last != Vector3.INF:
			biggest = maxf(biggest, at.distance_to(last))
		last = at
	assert_lt(biggest, 0.5, "the ring glides along the wall (largest step %.2f m)" % biggest)
	var far := _aim(mode, rig, Vector2(10.0, 9.0))
	assert_true(mode.refused, "far out on the rock: refused")
	assert_almost_eq(far.y, base + RoomLook.STUB_M, TOLERANCE_M, "the dot is on the ink cap")


func test_the_hand_over_a_near_stub_aims_at_the_floor_under_it_never_the_far_floor() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var mode := PlaceBrush.new()
	var base := _base(rig)
	# The hand on the south stub's top: the floor under it, 1 m down along the view (2.5 m on).
	var stub := _aim_home(mode, rig, Vector3(1.0, base + RoomLook.STUB_M, 3.5))
	assert_false(mode.refused, "a floor under the hand")
	assert_true(mode.through, "hidden behind the stub: an outline")
	assert_almost_eq(stub.y, base, TOLERANCE_M, "on the floor")
	var run := 1.0 / tan(deg_to_rad(HOME_PITCH_DEG)) * sqrt(0.5)
	var under := Vector2(1.0 - run, 3.5 - run)
	assert_lt(Vector2(stub.x, stub.z).distance_to(under), 0.1, "straight under the hand")
	assert_gt(stub.z, 0.0, "never the room's far side")
	# The hand on the ink cap just outside the east stub: the floor behind it.
	var cap := _aim_home(mode, rig, Vector3(4.3, base + RoomLook.STUB_M, 0.0))
	assert_false(mode.refused)
	assert_true(mode.through)
	assert_gt(cap.x, 1.5, "the near side of the room")
	# On the seen floor nothing is hidden and the point is the hand's.
	var open := _aim_home(mode, rig, Vector3(-2.0, base, -2.0))
	assert_false(mode.through, "seen")
	assert_lt(Vector2(open.x, open.z).distance_to(Vector2(-2.0, -2.0)), 0.01)


func test_the_hand_on_a_far_wall_holds_the_point_at_its_foot() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var mode := PlaceBrush.new()
	var base := _base(rig)
	for h in [0.5, 1.5, 2.5]:
		var at := _aim_home(mode, rig, Vector3(-4.0, base + h, 0.5))
		assert_false(mode.refused, "the west wall's face at %.1f m" % h)
		assert_almost_eq(at.y, base, TOLERANCE_M)
		assert_lt(Vector2(at.x, at.z).distance_to(Vector2(-4.0, 0.5)), 0.7, "its foot at %.1f m" % h)


## The largest step of the point as the hand's floor point walks across a wall in 0.1 m steps
## along `step` from `start`, and how many steps were refused.
func _walk(mode: PlaceBrush, rig: TerraRig, start: Vector2, step: Vector2) -> Vector2:
	var base := _base(rig)
	var last := Vector3.INF
	var biggest := 0.0
	var refused := 0
	for i in 31:
		var xz := start + step * 0.1 * i
		var at := _aim_home(mode, rig, Vector3(xz.x, base, xz.y))
		if mode.refused:
			refused += 1
			last = Vector3.INF
			continue
		assert_almost_eq(at.y, base, TOLERANCE_M, "on the floor at %s" % str(xz))
		if last != Vector3.INF:
			biggest = maxf(biggest, at.distance_to(last))
		last = at
	return Vector2(biggest, refused)


func test_a_walk_across_each_wall_keeps_the_point_calm_and_far_out_refuses() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var mode := PlaceBrush.new()
	var walks := {
		"east stub": [Vector2(2.5, 0.0), Vector2(1, 0)],
		"south stub": [Vector2(0.0, 2.0), Vector2(0, 1)],
		"west wall": [Vector2(-2.5, 0.0), Vector2(-1, 0)],
		"north wall": [Vector2(0.0, -2.0), Vector2(0, -1)],
	}
	for wall: String in walks:
		var w: Array = walks[wall]
		var got := _walk(mode, rig, w[0], w[1])
		assert_lt(got.x, 0.25, "%s: largest step %.2f m" % [wall, got.x])
	var base := _base(rig)
	_aim_home(mode, rig, Vector3(12.0, base + RoomLook.STUB_M, 10.0))
	assert_true(mode.refused, "far out on the rock: refused")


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


func test_a_click_beside_a_scaled_piece_places_and_one_on_it_takes_it() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var rule := _rule(rig)
	var centre := rig.editor.to_world(Vector3(-1.0, _base(rig), -1.0))
	var placed := rig.editor.place_prop(rule, centre, Vector3.UP)
	placed = rig.editor.scale_prop(placed, 3.0, rule)
	rig.editor.commit_prop_edit()
	var mode := PlaceBrush.new()
	_aim(mode, rig, Vector2(0.0, 0.0))
	var extent := float(rig.editor.prop_at(centre).get("radius", 0.0))
	assert_gt(extent, 0.0, "the piece is there")
	var on := centre + Vector3(extent * 0.3, 0.0, 0.0)
	var beside := centre + Vector3(extent * 0.8, 0.0, 0.0)
	assert_false(rig.editor.prop_at(beside).is_empty(), "beside it is within its pick extent")
	assert_false(mode.pick_at(rig.editor, on).is_empty(), "the hand on the piece takes it")
	assert_true(mode.pick_at(rig.editor, beside).is_empty(), "beside it a click places")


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
	# A piece is taken anywhere over its pick extent, as on main (no floor: pick_at is prop_at).
	var rule := rig.editor.species_rule("temperate_forest_summer_s1", "rock")
	var placed := rig.editor.place_prop(rule, ground, Vector3.UP)
	rig.editor.commit_prop_edit()
	assert_false(placed.is_empty(), "placed on open ground")
	var extent := float(rig.editor.prop_at(ground).get("radius", 0.0))
	var edge := ground + Vector3(extent * 0.8, 0.0, 0.0)
	assert_false(rig.editor.prop_at(edge).is_empty())
	assert_eq(mode.pick_at(rig.editor, edge), rig.editor.prop_at(edge), "the edge takes the piece")


func test_the_hint_row_names_the_piece_a_click_places() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var mode := PlaceBrush.new()
	mode.rule = _rule(rig)
	_aim(mode, rig, Vector2(0.0, 0.0))
	assert_eq(mode.hint_rows()[0], {"key": "Click", "action": "Place rock"})
	_aim(mode, rig, Vector2(10.0, 9.0))
	var off := mode.hint_rows()
	assert_eq(off.size(), 2, "far out on the rock the chips stay, so the row keeps its width")
	for row: Dictionary in off:
		assert_true(bool(row.get("off", false)), "%s reads off" % row["key"])
	assert_eq(PlaceBrush.REFUSED_TINT, CollapseMode.REFUSED_TINT, "refused in the suite's chalk")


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
	assert_eq(panel.place_note.text, "Click a room's floor to place a piece.", "one line")
	# Back to an open map: every group shows again under Other biomes, the note goes.
	assert_eq(panel.offer_place("", false), "")
	for biome_id: String in panel._place_foldouts:
		assert_true((panel._place_foldouts[biome_id] as Foldout).visible, biome_id)
	assert_eq(others.title, AuthoringPanel.OTHER_BIOMES)
	assert_false(panel.place_note.visible)


func test_a_picked_tile_in_a_closed_group_opens_its_group() -> void:
	var panel := _panel()
	var root := panel.palette_root
	var lead := PlaceTool.lead_biome(NewMap.create(100, DUNGEON, 77), root)
	panel.offer_place(lead, true)
	var others := panel._place_others as Foldout
	var other_id := ""
	for biome_id: String in _enclosed_ids(root):
		if biome_id != lead and panel.place_rows.has(biome_id):
			other_id = biome_id
	if other_id == "":
		pending("the library has one enclosed place")
		return
	var group := panel._place_foldouts[other_id] as Foldout
	assert_true(others.is_ancestor_of(group), "under Other places")
	others.expanded = false
	group.expanded = false
	var key := String(AuthoringPanel.place_species(other_id, root)[0]["key"])
	var row := panel.place_rows[other_id] as TileRow
	var id := StringName(other_id + "|" + key)
	row.select(id)
	row.selection_changed.emit(id)
	assert_true(group.expanded, "its group opens")
	assert_true(others.expanded, "and Other places with it")
