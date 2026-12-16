extends GutTest

## What a water dressing refresh marks as edited (docs/history/painter_log.md "Zone maps"):
## WaterDressing.changed_rect bounds exactly the samples whose dressing bytes changed,
## AuthoredTerrain.refresh_water_dressing emits that rect (nothing when the dressing is unchanged,
## the whole grid when the layers re-table), and after each kind of edit the painted ground's zone
## maps and the water field, kept by rects, hold the bytes a whole rebuild gives: a raise beside
## water, a raise far from water, and a dressing change along the map's edge.

const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}
const FIELD_ARRAYS := [
	"ground",
	"w",
	"ew",
	"depth",
	"energy",
	"steep",
	"shore",
	"lateral",
	"spill",
	"calm",
	"owner",
	"foot",
]
const BED := -1.0
const LEVEL := -0.2

var _map: Node3D = null
var _doc: MapDocument = null
var _editor: AuthoringEditor = null
var _surfaces: PainterSurfaces = null
var _field: PainterWaterField = null
var _edits: Array[Rect2i] = []
var _rigs: Array[TerraRig] = []


func after_each() -> void:
	if _field != null:
		_field.detach()
	if _surfaces != null:
		_surfaces.release()
	_field = null
	_surfaces = null
	_editor = null
	_edits.clear()
	TerraRig.free_all(_rigs)


# ---------------------------------------------------------------- changed_rect, pure


func _field_bytes(columns: int, rows: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(columns * rows * WaterDressing.CHANNELS)
	return out


## `field` with the bytes of the samples in `rect` set to `value` in channel `channel`.
func _with(field: PackedByteArray, columns: int, rect: Rect2i, channel: int) -> PackedByteArray:
	var out := field.duplicate()
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			out[(z * columns + x) * WaterDressing.CHANNELS + channel] = 200
	return out


func test_equal_fields_change_nothing_and_a_new_size_changes_all() -> void:
	var a := _field_bytes(30, 20)
	assert_eq(WaterDressing.changed_rect(a, a.duplicate(), 30, 20), Rect2i())
	assert_eq(WaterDressing.changed_rect(PackedByteArray(), PackedByteArray(), 30, 20), Rect2i())
	assert_eq(WaterDressing.changed_rect(PackedByteArray(), a, 30, 20), Rect2i(0, 0, 30, 20))
	assert_eq(WaterDressing.changed_rect(a, PackedByteArray(), 30, 20), Rect2i(0, 0, 30, 20))


func test_the_rect_bounds_every_changed_sample() -> void:
	var a := _field_bytes(40, 30)
	for case: Array in [
		[[Rect2i(5, 6, 3, 2)], 0, Rect2i(5, 6, 3, 2)],
		[[Rect2i(0, 0, 1, 1)], 3, Rect2i(0, 0, 1, 1)],
		[[Rect2i(39, 29, 1, 1)], 3, Rect2i(39, 29, 1, 1)],
		[[Rect2i(0, 12, 40, 1)], 1, Rect2i(0, 12, 40, 1)],
		# A diagonal: the left bound moves on every row, the right one too.
		[[Rect2i(30, 2, 2, 1), Rect2i(20, 9, 2, 1), Rect2i(3, 20, 2, 1)], 2, Rect2i(3, 2, 29, 19)],
		[[Rect2i(12, 4, 1, 1), Rect2i(37, 4, 1, 1), Rect2i(25, 27, 1, 3)], 1, Rect2i(12, 4, 26, 26)],
	]:
		var b := a
		for rect: Rect2i in case[0]:
			b = _with(b, 40, rect, int(case[1]))
		assert_eq(WaterDressing.changed_rect(a, b, 40, 30), case[2], str(case))


# ---------------------------------------------------------------- the editor and the painted look


## An editor over a flat 24 m map, painted, with the water field drawing it; with `water` a river
## already lies along z = 0 in a carved bed.
func _editor_on(water: bool) -> void:
	_map = Node3D.new()
	_map.name = "LevelMap"
	add_child_autofree(_map)
	_doc = MapDocument.create_flat(Vector2i(24, 24), "grass_meadow", "v", 9)
	if water:
		var heights := _doc.heights.duplicate()
		for z in _doc.samples_z():
			for x in _doc.samples_x():
				var p := _doc.sample_to_world(Vector2(x, z))
				if absf(p.x) <= 9.0 and absf(p.y) <= 1.5:
					heights[_doc.sample_index(x, z)] = BED
		_doc.heights = heights
		var line := PackedVector2Array([Vector2(-9, 0), Vector2(9, 0)])
		_doc.water_bodies.append(
			WaterBody.river(1, line, PackedFloat32Array([1.5, 1.5]), WaterBody.Depth.WAIST, LEVEL)
		)
		WaterDressing.refresh(_doc)
	var terrain := AuthoredTerrain.create(_doc)
	_map.add_child(terrain)
	var scatter := AuthoredScatter.create()
	scatter.name = MapSourceLoader.SCATTER_NODE
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	_map.add_child(scatter)
	if water:
		AuthoredWater.refresh_map(_map, _doc)
		_water().finish_refresh()
	_editor = AuthoringEditor.create(_doc, _map, AuthoringHistory.new())
	_editor.scatter.attach_document(_doc)
	_surfaces = PainterSurfaces.new()
	assert_true(_surfaces.paint(_map, STATE), "painted")
	_field = PainterWaterField.new()
	var material := ShaderMaterial.new()
	material.shader = load(PainterWater.SHADER) as Shader
	assert_true(_field.attach(_map, material))
	await _settle()
	terrain.ground_edited.connect(func(rect: Rect2i) -> void: _edits.append(rect))


func _water() -> AuthoredWater:
	return _map.get_node_or_null(NodePath(AuthoredWater.NODE_NAME)) as AuthoredWater


## Lands every part of the edit, then the painted look's own follow-ups (the zone maps' deferred
## rebuild, the water field's flush on the next frame).
func _settle() -> void:
	if _editor != null:
		_editor.finish_height_work()
	if _water() != null:
		_water().finish_refresh()
	for i in 3:
		await get_tree().process_frame
	# A whole zone build after an edit runs on a worker and may not have landed in three frames on
	# a slow machine: land it, and the edits that waited for it, here (bounded: a landing's
	# follow-up may start one more).
	# A water field flush over PainterWaterField.ASYNC_SAMPLES runs on a worker too: landed here,
	# it must equal the synchronous update.
	for k in 4:
		var landed := _field != null and _field.finish_update()
		var zoned := _surfaces != null and _surfaces.finish_zones()
		if not (landed or zoned):
			break


func _grid() -> Rect2i:
	return Rect2i(0, 0, _doc.samples_x(), _doc.samples_z())


## The water field a fresh PainterWaterField builds over the map as it is now: on a map with a
## terrain section the field follows the session's derive, so its whole build is a new field
## attached to the same map, not WaterField.build of the document.
func _fresh_field() -> WaterField:
	var fresh := PainterWaterField.new()
	var material := ShaderMaterial.new()
	material.shader = load(PainterWater.SHADER) as Shader
	assert_true(fresh.attach(_map, material), "a fresh field attaches")
	for k in 4:
		await get_tree().process_frame
		if not fresh.finish_update():
			break
	var whole := fresh.field
	fresh.detach()
	return whole


## The kept zone maps and water field against a whole rebuild of the document as it is now
## (`whole`, the water field's; WaterField.build of the document when null).
func _check(label: String, whole: WaterField = null) -> void:
	var zones := _surfaces.zones()
	var char_map := GroundZoneMaps.char_image(_doc)
	var biome := GroundZoneMaps.biome_zone_image(_doc)
	assert_eq(zones.zone.get_data(), GroundZoneMaps.zone_image(_doc).get_data(), "%s: zone" % label)
	assert_eq(zones.char_map == null, char_map == null, "%s: char map" % label)
	assert_eq(zones.biome == null, biome == null, "%s: biome zone map" % label)
	if whole == null:
		whole = WaterField.build(_doc)
	assert_not_null(whole, "%s: a whole build" % label)
	if whole == null:
		return
	var kept := _field.field
	var differ := PackedStringArray()
	for name: String in FIELD_ARRAYS:
		if kept.get(name) != whole.get(name):
			differ.append("%s (%d samples)" % [name, _count_differing(kept.get(name), whole.get(name))])
	if kept.events != whole.events:
		differ.append("events")
	assert_eq(differ, PackedStringArray(), "%s: the water field equals a whole build" % label)


static func _count_differing(a: Variant, b: Variant) -> int:
	if typeof(a) != typeof(b) or a.size() != b.size():
		return -1
	var n := 0
	for i in a.size():
		if a[i] != b[i]:
			n += 1
	return n


## The editor over a flat 24 m map with a terrain section and a river along z = 0 carved by the
## core, painted, with the water field drawing it, settled; false (the test pending) without the
## native library.
func _section_on() -> bool:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return false
	_doc = MapDocument.create_flat(Vector2i(24, 24), "grass_meadow", "v", 9)
	var rig := await TerraRig.over(self, _doc)
	_rigs.append(rig)
	_map = rig.root
	_editor = rig.editor
	assert_true(await TerraRig.settle(get_tree(), _rigs), "the load settles")
	var line := PackedVector2Array([Vector2(-9, 0), Vector2(0, 0), Vector2(9, 0)])
	var id := _editor.terra.carve_river(line, PackedFloat32Array([1.5]), WaterBody.Depth.WAIST)
	assert_gt(id, 0, "a river")
	assert_true(await TerraRig.settle(get_tree(), _rigs), "the river lands")
	_surfaces = PainterSurfaces.new()
	assert_true(_surfaces.paint(_map, STATE), "painted")
	_field = PainterWaterField.new()
	var material := ShaderMaterial.new()
	material.shader = load(PainterWater.SHADER) as Shader
	assert_true(_field.attach(_map, material))
	await _settle()
	_editor.terrain.ground_edited.connect(func(rect: Rect2i) -> void: _edits.append(rect))
	return true


## A Raise stroke at `at` on the section map, landed with the painted look's follow-ups.
func _raise(at: Vector3) -> void:
	assert_true(_editor.begin_height_stroke(HeightBrush.RAISE))
	for _frame in 30:
		_editor.stroke_dab(at, at + Vector3(1, 0, 0), 1.5, 1.0 / 30.0)
		_editor.flush()
	assert_true(_editor.end_stroke())
	assert_true(await TerraRig.settle(get_tree(), _rigs), "the stroke lands")
	await _settle()


func test_a_raise_beside_water_keeps_the_maps_whole_equal() -> void:
	if not await _section_on():
		return
	await _raise(Vector3(-2, 0, 2.5))
	assert_false(_grid() in _edits, "no whole-grid edit")
	_check("raise beside water", await _fresh_field())


func test_a_raise_far_from_water_marks_no_dressing() -> void:
	if not await _section_on():
		return
	var before := _doc.water_dressing
	await _raise(Vector3(-6, 0, 9))
	assert_eq(
		WaterDressing.changed_rect(before, _doc.water_dressing, _grid().size.x, _grid().size.y),
		Rect2i(),
		"the dressing did not change"
	)
	assert_false(_grid() in _edits, "no whole-grid edit")
	_check("raise far from water", await _fresh_field())


func test_a_dressing_change_at_the_map_edge_marks_it_there() -> void:
	await _editor_on(true)
	var columns := _grid().size.x
	var rows := _grid().size.y
	# The corner samples and a strip along the right edge get a wet shore.
	var rect := Rect2i(columns - 3, rows - 6, 3, 6)
	var wet := _with(_doc.water_dressing, columns, rect, 1)
	wet = _with(wet, columns, Rect2i(0, 0, 2, 1), 1)
	_doc.water_dressing = wet
	_editor.terrain.refresh_water_dressing()
	await _settle()
	assert_eq(_edits, [Rect2i(0, 0, columns, rows)] as Array[Rect2i], "both corners: the grid")
	_edits.clear()
	_doc.water_dressing = _with(_doc.water_dressing, columns, Rect2i(columns - 1, 4, 1, 3), 0)
	_editor.terrain.refresh_water_dressing()
	await _settle()
	assert_eq(_edits, [Rect2i(columns - 1, 4, 1, 3)] as Array[Rect2i], "the edge strip alone")
	assert_eq(_surfaces.zones().last_rect, Rect2i(columns - 2, 3, 2, 5), "grown inside the grid")
	_check("edge")
	_edits.clear()
	_editor.terrain.refresh_water_dressing()
	await _settle()
	assert_eq(_edits, [] as Array[Rect2i], "an unchanged dressing marks nothing")
