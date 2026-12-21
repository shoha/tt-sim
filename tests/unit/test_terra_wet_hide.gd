extends GutTest
## Plants in new water go on the water's landing frame (ScatterHide, TerraBridge "Plants in new
## water"): over the corpus map (TerraRig) with the switch on and a meadow painted over it, a
## released river's landing hides every scatter row standing in the derive's water at once (each
## one's settled instance collapsed), and once the water and the scatter's regeneration have
## landed nothing is hidden and the rows are those the same release grows with the hide off.

const MEADOW := "grassland_meadow_summer_s1"
const EAST_FLANK := [Vector2(46, 11), Vector2(40, 10.5), Vector2(34, 11), Vector2(29, 12)]

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	for rig in _rigs:
		if is_instance_valid(rig.root):
			rig.root.free()
	_rigs.clear()


## A level grid of 4 x 3 samples at 1 m from (0, 0), water 0.3 m deep on its right column and 0.02
## m (a film) on the one beside it.
func _grid() -> Dictionary:
	var h := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
	var wl := PackedFloat32Array([0, 0, 0.02, 0.3, 0, 0, 0.02, 0.3, 0, 0, 0.02, 0.3])
	return {
		"h": h,
		"wl": wl,
		"grid": Vector2i(4, 3),
		"origin": Vector2.ZERO,
		"step": Vector2.ONE,
		"rect": Rect2i(0, 0, 4, 3),
	}


func _row(rows: PackedFloat32Array, x: float, z: float) -> void:
	rows.append_array(PackedFloat32Array([x, 0, z, 0, 0, 0, 1, 1, 1, 1]))


func test_wet_rows_are_the_rows_over_deep_enough_water() -> void:
	var rows := PackedFloat32Array()
	_row(rows, 0.2, 1.0)  # dry
	_row(rows, 2.1, 1.0)  # the film: kept
	_row(rows, 2.8, 0.1)  # nearest sample (3, 0): deep
	_row(rows, 3.4, 2.0)  # deep
	_row(rows, 9.0, 1.0)  # off the grid
	assert_eq(ScatterHide.wet_rows(rows, _grid()), PackedInt32Array([2, 3]))
	var wet := _grid()
	wet["rect"] = Rect2i(0, 1, 4, 2)
	assert_eq(ScatterHide.wet_rows(rows, wet), PackedInt32Array([3]), "only within the rect")


func _rig(hide: bool) -> TerraRig:
	var rig := await TerraRig.build(self, true, true)
	_rigs.append(rig)
	rig.session().bridge.set("hide_wet", hide)
	var editor := rig.editor
	assert_true(editor.begin_stroke(MaskBrush.PAINT, MEADOW))
	for z in range(-18, 19, 2):
		editor.stroke_dab(Vector3(-18, 0, z), Vector3(18, 0, z), 2.0, 3.0)
	editor.end_stroke()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the meadow grows")
	return rig


func _river(rig: TerraRig) -> int:
	var line := PackedVector2Array()
	for p: Vector2 in EAST_FLANK:
		line.append(rig.corpus.at(p.x, p.y))
	return rig.editor.terra.carve_river(line, PackedFloat32Array([1.4]), 1)


## Rows of `scatter` (`by_cell`: its rows or its shown rows per cell) standing in `wet`'s water.
func _wet_count(scatter: AuthoredScatter, wet: Dictionary, shown: bool) -> int:
	var n := 0
	for cell: Vector2i in scatter.cell_keys():
		var by_asset: Dictionary = (
			scatter.hidden.shown_rows(scatter, cell) if shown else scatter.cell_rows(cell)
		)
		for asset_id: String in by_asset:
			n += ScatterHide.wet_rows(by_asset[asset_id], wet).size()
	return n


func test_a_released_rivers_plants_go_on_its_landing_frame() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var on := await _rig(true)
	var off := await _rig(false)
	var scatter := on.editor.scatter
	assert_gt(scatter.cell_keys().size(), 4, "the meadow's cells")
	for rig in [on, off]:
		assert_gt(_river(rig), 0, "the river is released")
	var bridge := on.session().bridge as TerraBridge
	var frames := 0
	while not bridge.hiding and frames < TerraRig.MAX_FRAMES:
		on.editor.step_height_work()
		off.editor.step_height_work()
		await get_tree().process_frame
		frames += 1
	assert_true(bridge.hiding, "the landing hid rows")
	# The frame after the conversion landed with the bed (the hide comes with it, and the water
	# editor's landing and the regeneration may follow within the frame in this rig).
	var root := on.root
	var wet := TerraWaterBodies.of(root).levels()
	wet["rect"] = Rect2i(Vector2i.ZERO, wet["grid"])
	var standing := _wet_count(scatter, wet, false)
	var summary := (
		"river landing: %d rows hidden (%d collapsed, %d painted) in %d us, "
		+ "%d still standing in water, frame %d"
	)
	(
		gut
		. p(
			(
				summary
				% [
					bridge.last_hidden,
					scatter.hidden.last_collapsed,
					scatter.hidden.last_painted,
					bridge.last_hide_usec,
					standing,
					frames,
				]
			)
		)
	)
	assert_gt(bridge.last_hidden, 20, "the meadow stood where the river runs")
	assert_eq(_wet_count(scatter, wet, true), 0, "none of them is drawn")
	assert_true(scatter.hidden.count() >= standing, "each still standing is listed hidden")
	assert_eq(
		scatter.hidden.last_collapsed + scatter.hidden.last_painted,
		bridge.last_hidden,
		"each MultiMesh row collapsed and each procedural Painted row hidden via shown_rows"
	)
	assert_true(await TerraRig.settle(get_tree(), [on, off]), "both idle")
	assert_false(bridge.hiding, "shown again once the regeneration landed")
	assert_true(scatter.hidden.is_empty(), "nothing is hidden")
	assert_eq((off.session().bridge as TerraBridge).last_hidden, 0, "the hide off hid nothing")
	assert_eq(
		scatter.rows_by_asset(), off.editor.scatter.rows_by_asset(), "the rows grown as today"
	)
	assert_eq(_wet_count(scatter, wet, false), 0, "the regeneration took them out")


func _row_count(scatter: AuthoredScatter) -> int:
	var n := 0
	for rows: PackedFloat32Array in scatter.rows_by_asset().values():
		n += rows.size() / MapDocument.ROW_STRIDE
	return n


## A live stroke's drop (TerraBridge.drop) over the meadow's western half, every row deep.
func _live_hide(rig: TerraRig) -> int:
	var bridge := rig.session().bridge as TerraBridge
	var doc := rig.editor.document
	var rect := Rect2i(0, 0, doc.samples_x() / 2, doc.samples_z())
	bridge._hide_wet(rect, {"deep": func(_at: Vector2) -> bool: return true})
	bridge.live_hid = true
	return bridge.last_hidden


## The drop's rows leave the scatter on the frame after the hide, not in it (the two passes in one
## frame cost 30-36 ms), and only they leave.
func test_a_live_drop_takes_its_rows_out_a_frame_after_the_hide() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig(true)
	var scatter := rig.editor.scatter
	var bridge := rig.session().bridge as TerraBridge
	var before := _row_count(scatter)
	var hid := _live_hide(rig)
	assert_gt(hid, 20, "the rule hid the meadow's western half")
	bridge.step()
	assert_true(bridge.hiding, "not taken out in the hide's frame")
	assert_eq(scatter.hidden.count(), hid, "still listed hidden")
	assert_eq(_row_count(scatter), before, "still the scatter's rows, collapsed")
	await get_tree().process_frame
	bridge.step()
	gut.p("drop: %d rows hidden in %d us" % [hid, bridge.last_hide_usec])
	assert_false(bridge.hiding, "taken out on the next frame")
	assert_true(scatter.hidden.is_empty(), "none listed")
	assert_eq(_row_count(scatter), before - hid, "the hidden rows are gone, the rest kept")


## An undo between the hide and the drop: the drop waits for the undo's regeneration and then
## takes out what is still hidden; nothing stays hidden or listed.
func test_an_undo_between_the_hide_and_the_drop_is_safe() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig(true)
	var scatter := rig.editor.scatter
	var bridge := rig.session().bridge as TerraBridge
	assert_gt(_live_hide(rig), 20, "the rule hid rows")
	bridge.step()
	assert_true(bridge.hiding, "the drop waits a frame")
	assert_ne(rig.history.undo(), "", "the meadow's paint is undone")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the undo lands")
	for i in 3:
		bridge.step()
		await get_tree().process_frame
	assert_false(bridge.hiding, "the drop ran after the undo")
	assert_true(scatter.hidden.is_empty(), "none listed")
	assert_false(bridge.live_hid, "the live drop is over")
