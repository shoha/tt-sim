extends GutTest

## AuthoringEditor's height strokes on a map with a terrain section (the terrain core's route,
## docs/systems/terraform.md "The editor"): a sculpt stroke changes the document's heights, the
## terrain and collision follow it, generated plants and placed props stay on the ground, and one
## history entry undoes and redoes all of it; a canceled stroke leaves no trace. Uses the built-in
## palette (temperate forest), like test_authoring_editor.gd. MultiMesh transforms read back as
## identity headless, so rows are checked, not nodes. Every test but the dressed map's needs the
## native library and is pending without it.

const BIOME := "temperate_forest_summer_s1"
const GRASS := BIOME + "/Grass_Grass_v0_temperate_forest"

var _rigs: Array[TerraRig] = []
var _doc: MapDocument = null


func before_each() -> void:
	_doc = MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)


func after_each() -> void:
	TerraRig.free_all(_rigs)


## The editor over `_doc` given a terrain section, settled; null (the test pending) without the
## native library.
func _editor() -> AuthoringEditor:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return null
	var rig := await TerraRig.over(self, _doc)
	_rigs.append(rig)
	assert_true(await _settle(), "the load settles")
	return rig.editor


func _settle() -> bool:
	return await TerraRig.settle(get_tree(), [_rigs.back()])


func _history() -> AuthoringHistory:
	return (_rigs.back() as TerraRig).history


func _ground(p: Vector2) -> float:
	return ScatterGenerator.document_fields(_doc, "").height_at.call(p)


func _rows(points: Array) -> PackedFloat32Array:
	var rows := PackedFloat32Array()
	for p in points:
		rows.append_array([p.x, _ground(p), p.y, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0])
	return rows


## A held raise of a 4 m brush at `at` for `seconds`, in frames of 1/30 s as SculptBrush feeds it
## (HeightBrush.raise_speed: 0.4 m per second at the center, so six seconds make a hill about
## 2.4 m high).
func _raise(editor: AuthoringEditor, at: Vector3, seconds: float = 6.0) -> void:
	assert_true(editor.begin_height_stroke(HeightBrush.RAISE))
	for _frame in int(seconds * 30.0):
		editor.stroke_dab(at, at + Vector3(0.01, 0, 0), 4.0, 1.0 / 30.0)
		editor.flush()


## An undo or a redo stepped as AuthoringController steps it: behind the presses and the ground work
## in flight (GroundPresses.defer), else at once.
func _step(editor: AuthoringEditor, redo: bool) -> void:
	var step := _history().redo if redo else _history().undo
	if not editor.presses.defer(step):
		step.call()


## A sculpt under a boulder, then a second boulder placed in its cell; both undone, then both
## redone quickly: the sculpt's redo is still landing when the placement's redo is stepped. The
## landing puts back the prop cells the sculpt reached as they stood after it, so the placement's
## redo waits behind it (GroundPresses.defer) and both boulders stand.
func test_a_prop_redone_behind_a_landing_sculpt_redo_stands() -> void:
	var editor := await _editor()
	if editor == null:
		return
	var rule := editor.species_rule(BIOME, "boulder")
	editor.place_prop(rule, Vector3(1, 0, 1), Vector3.UP)
	editor.commit_prop_edit()
	_raise(editor, Vector3.ZERO, 2.0)
	assert_true(editor.end_stroke())
	assert_true(await _settle(), "the stroke lands")
	assert_false(editor.place_prop(rule, Vector3(3, 0, 2), Vector3.UP).is_empty(), "the second")
	editor.commit_prop_edit()
	var standing := editor.props.rows_by_asset()
	_step(editor, false)
	_step(editor, false)
	assert_true(await _settle(), "both undos land")
	_step(editor, true)
	assert_true(editor.has_height_work(), "the sculpt's redo is landing")
	_step(editor, true)
	assert_true(await _settle(), "both redos land")
	var asset: String = standing.keys()[0]
	assert_eq(
		(editor.props.rows_by_asset().get(asset, []) as Array).size(),
		(standing[asset] as Array).size(),
		"both boulders stand"
	)
	assert_eq(editor.props.rows_by_asset(), standing, "as before the undos")
	assert_false(_history().can_redo(), "and the history has both redone")


func test_a_sculpt_stroke_moves_plants_and_props_and_undoes_as_one() -> void:
	var editor := await _editor()
	if editor == null:
		return
	var history := _history()
	var rule := editor.species_rule(BIOME, "boulder")
	var handle := editor.place_prop(rule, Vector3(1, 0, 1), Vector3.UP)
	editor.commit_prop_edit()
	var near := Vector2(2.0, 0.5)
	var far := Vector2(8.5, 8.5)
	editor.scatter.set_cells({Vector2i.ZERO: {GRASS: _rows([near, far])}}, false)
	var start_heights := _doc.heights.duplicate()
	var start_props := editor.props.rows_by_asset()
	_raise(editor, Vector3.ZERO)
	assert_true(editor.end_stroke())
	assert_true(await _settle(), "the stroke lands")
	assert_eq(history.undo_count(), 2, "the placement and the stroke")
	assert_ne(_doc.heights, start_heights)
	var raised_heights := _doc.heights.duplicate()
	var rows: PackedFloat32Array = editor.scatter.cell_rows(Vector2i.ZERO)[GRASS]
	assert_gt(rows[1], 1.0, "the plant on the hill rose with it")
	# Rows are on the saved grid (MapDocumentIO.ROW_STEP).
	var step := MapDocumentIO.ROW_STEP
	assert_almost_eq(rows[1], _ground(near), step, "onto the ground")
	assert_almost_eq(rows[11], _ground(far), step, "the plant off the hill stays on its ground")
	var prop: PackedFloat32Array = editor.props.rows_by_asset()[handle.asset_id]
	# A rock prop stands on the flank's normal and is re-bedded on its tilted base
	# (GroundSnap.bed_under over GroundSnap.footing_radius), so no part of the boulder floats.
	var base := GroundSnap.footing_radius(rule) * prop[7]
	assert_gt(base, 0.0)
	assert_gt(PropRows.row_up(prop).angle_to(Vector3.UP), 0.1, "tilted with the flank")
	assert_almost_eq(prop[1], _bed(rule, prop), step * 0.5 + 1e-6, "the prop is re-bedded")
	assert_lt(prop[1], _ground(Vector2(1, 1)), "below its origin's ground on the slope")
	var raised_props := editor.props.rows_by_asset()
	history.undo()
	assert_true(await _settle(), "the undo lands")
	assert_eq(_doc.heights, start_heights, "undo restores the heights")
	assert_eq(editor.props.rows_by_asset(), start_props, "and the prop")
	rows = editor.scatter.cell_rows(Vector2i.ZERO)[GRASS]
	assert_almost_eq(rows[1], _ground(near), step, "and puts the plant back on the ground")
	history.redo()
	assert_true(await _settle(), "the redo lands")
	assert_eq(_doc.heights, raised_heights, "redo")
	assert_eq(editor.props.rows_by_asset(), raised_props)
	rows = editor.scatter.cell_rows(Vector2i.ZERO)[GRASS]
	assert_almost_eq(rows[1], _ground(near), step)


## The exact bed of a prop row at (1, 1) of `rule` on the flank: taken from the flank's exact
## normal, as GroundSnap.rebed_props does, not from the row's own up axis, which is on the ROW_STEP
## grid and turns by up to about a milliradian (by how much depends on the random yaw); over a
## footing of up to a meter that moves the bed by more than one step (measured: 23 of 300 yaws).
func _bed(rule: Dictionary, prop: PackedFloat32Array) -> float:
	var grid := GroundSnap.grid_of(_doc)
	var at: Vector2 = (Vector2(1, 1) + grid.half) / grid.step
	var flank := ScatterGenerator.triangle_normal(_doc.heights, grid.columns, grid.rows, at, grid.step)
	return GroundSnap.bed_under(
		_doc.heights,
		grid,
		Vector2(1, 1),
		GroundSnap.footing_radius(rule) * prop[7],
		RockKeep.capped_up(flank, RockKeep.MAX_TILT_RAD)
	)


func test_a_rebedded_prop_sits_on_its_exact_bed_whatever_its_yaw() -> void:
	var editor := await _editor()
	if editor == null:
		return
	var history := _history()
	var step := MapDocumentIO.ROW_STEP
	for seed_value in 16:
		# The same ground for every yaw: each placement and its stroke are undone after.
		editor.seed_placement(seed_value)
		var rule := editor.species_rule(BIOME, "boulder")
		var handle := editor.place_prop(rule, Vector3(1, 0, 1), Vector3.UP)
		editor.commit_prop_edit()
		_raise(editor, Vector3.ZERO)
		editor.end_stroke()
		assert_true(await _settle(), "lands with yaw seed %d" % seed_value)
		var prop: PackedFloat32Array = editor.props.rows_by_asset()[handle.asset_id]
		var bed := _bed(rule, prop)
		assert_almost_eq(prop[1], bed, step * 0.5 + 1e-6, "re-bedded with yaw seed %d" % seed_value)
		history.undo()
		history.undo()
		assert_true(await _settle(), "the undo lands with yaw seed %d" % seed_value)


func test_a_canceled_sculpt_leaves_no_trace() -> void:
	var editor := await _editor()
	if editor == null:
		return
	var rows := _rows([Vector2(1.0, 1.0)])
	editor.scatter.set_cells({Vector2i.ZERO: {GRASS: rows}}, false)
	var start := _doc.heights.duplicate()
	_raise(editor, Vector3.ZERO)
	editor.cancel_stroke()
	assert_true(await _settle(), "the cancel lands")
	assert_eq(_doc.heights, start)
	assert_eq(editor.scatter.cell_rows(Vector2i.ZERO)[GRASS], rows, "the plant is back")
	assert_eq(_history().undo_count(), 0)
	assert_false(editor.is_stroking())


func test_the_brush_finds_the_new_ground_mid_stroke_and_the_collision_at_the_end() -> void:
	var editor := await _editor()
	if editor == null:
		return
	await wait_physics_frames(2)
	_raise(editor, Vector3.ZERO)
	assert_true(editor.is_sculpting())
	assert_true(await _settle(), "the held stroke's ground lands")
	var down := Vector3(0.4, -1.0, 0.3).normalized()
	var ground := editor.raycast_ground(Vector3(0.3, 0, 0.2) - down * 40.0, down)
	assert_false(ground.is_empty(), "the march finds the ground")
	var at: Vector3 = ground.get("position", Vector3.ZERO)
	# The held derive's ground, which the editor reads; the document's heights take it at the end.
	assert_almost_eq(at.y, editor.ground_height_at(at), 0.001, "on the surface")
	assert_gt(at.y, 1.0, "the raised surface")
	editor.end_stroke()
	assert_true(await _settle(), "the stroke lands")
	await wait_physics_frames(2)
	var space := (_rigs.back() as TerraRig).root.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
		Vector3(0.3, 50, 0.2), Vector3(0.3, -50, 0.2), 1
	)
	var hit := space.intersect_ray(query)
	assert_false(hit.is_empty())
	if not hit.is_empty():
		assert_almost_eq(hit.position.y, _ground(Vector2(0.3, 0.2)), 0.01, "collision at the end")


func test_sculpting_is_refused_on_a_dressed_map() -> void:
	_doc.has_base_map = true
	var map := Node3D.new()
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(_doc))
	var editor := AuthoringEditor.create(_doc, map, AuthoringHistory.new())
	assert_false(editor.can_sculpt())
	assert_false(editor.begin_height_stroke(HeightBrush.RAISE))
	assert_false(editor.is_stroking())


func test_flatten_holds_the_height_under_the_press() -> void:
	var editor := await _editor()
	if editor == null:
		return
	_raise(editor, Vector3.ZERO, 6.0)
	editor.end_stroke()
	assert_true(await _settle(), "the raise lands")
	var target := editor.ground_height_at(Vector3(0.5, 0, 0.0))
	assert_gt(target, 1.0)
	assert_true(editor.begin_height_stroke(HeightBrush.FLATTEN, target))
	for _frame in 40:
		editor.stroke_dab(Vector3(3, 0, 0), Vector3(3, 0, 0), 3.0, 0.1)
		editor.flush()
	editor.end_stroke()
	assert_true(await _settle(), "the flatten lands")
	assert_almost_eq(editor.ground_height_at(Vector3(3, 0, 0)), target, 0.02)
	assert_eq(_history().undo_count(), 2)


func test_a_wide_stroke_settles_every_chunk() -> void:
	var editor := await _editor()
	if editor == null:
		return
	_raise(editor, Vector3(-10, 0, -10), 1.0)
	editor.stroke_dab(Vector3(-10, 0, -10), Vector3(12, 0, 12), 8.0, 1.0)
	editor.flush()
	editor.end_stroke()
	assert_true(await _settle(), "the stroke lands")
	assert_false(editor.has_height_work(), "no height work left")
	var root := (_rigs.back() as TerraRig).root
	var terrain := root.get_node("AuthoredTerrain") as AuthoredTerrain
	assert_false(terrain.has_unsettled_chunks(), "every edited chunk settled")
