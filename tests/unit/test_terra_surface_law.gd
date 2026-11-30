extends GutTest
## The derive law's surface part (card terraform-p3-surfaces; docs/systems/terraform.md "The
## bridge"): with the switch on, the ground's paint consumers follow the derive's own planes on
## every held Paint frame, with no document write until the stroke's settled write. After every
## frame of a coat (the map's first, then a second on the same surface), the ground's paint index
## and weight maps hold the derive's planes (TerraDerive.doc_surfaces) and its broad tint mirror is
## the tint of those planes; after the release the document's planes are the derive's again (the
## bridge law). The zone maps fed a block of the derive's planes (PainterZoneMaps.update_from)
## equal a whole build of a document holding them.

const CHANNELS := MapDocument.SURFACE_CHANNELS

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	TerraCore.switch_override = null
	for rig in _rigs:
		if is_instance_valid(rig.root):
			rig.root.free()
	_rigs.clear()


func test_held_paint_frames_follow_the_derive_planes() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraCore.switch_override = true
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the load settles")
	var a := rig.corpus.at(20, 20)
	await _coat(rig, Vector2(a.x, a.y), "the first coat", false)
	await _coat(rig, Vector2(a.x, a.y + 3.0), "a second coat", true)


## One coat of cobblestone through the editor, frame by frame, the law checked after each; with
## `lagging` the document's planes must stay as they were until the release (the held frames land
## from the derive alone).
func _coat(rig: TerraRig, at: Vector2, what: String, lagging: bool) -> void:
	var e := rig.editor
	var bridge: TerraBridge = e.terra.session().bridge
	assert_true(e.begin_surface_stroke("cobblestone", false), what + ": the press opens a coat")
	assert_true(await TerraRig.settle(get_tree(), [rig]), what + ": the table lands")
	var before := rig.doc.surface_weights.duplicate()
	var held_landings := e.terra.paint.landings
	for k in 6:
		var p := e.to_world(Vector3(at.x + k, 0, at.y))
		e.stroke_dab(p, e.to_world(Vector3(at.x + k + 1, 0, at.y + 0.5)), 2.0, 1.0 / 30.0)
		e.flush()
		await get_tree().process_frame
		if not e.terra.session().is_ready():
			continue
		_assert_consumers(rig, "%s, frame %d" % [what, k])
		if lagging:
			assert_eq(rig.doc.surface_weights, before, "%s, frame %d: no document write" % [what, k])
			assert_true(
				e.terrain.layer_binding().held_surfaces.is_valid(),
				"%s: held_surfaces serves the planes" % what
			)
	if lagging:
		assert_gt(e.terra.paint.landings, held_landings, what + ": held frames landed")
		assert_true(bridge._held_paint.has_area(), what + ": the held rect waits for the write")
	assert_true(e.end_stroke(), what + ": the coat changed the ground")
	assert_true(await TerraRig.settle(get_tree(), [rig]), what + ": settles")
	assert_false(
		e.terrain.layer_binding().held_surfaces.is_valid(), what + ": the settled write ends the hold"
	)
	var fresh := TerraCache.derive_for(rig.doc.terra, rig.doc)
	assert_true(
		fresh.call("doc_surfaces", Rect2i()) == rig.doc.surface_weights,
		what + ": the planes are a fresh derive's"
	)
	assert_ne(rig.doc.surface_weights, before, what + ": the planes moved")
	_assert_consumers(rig, what + ", settled")


## The ground's paint maps and broad tint mirror against the settled derive's planes.
func _assert_consumers(rig: TerraRig, what: String) -> void:
	var derive: RefCounted = rig.editor.terra.session().settled_derive()
	var planes: PackedByteArray = derive.call("doc_surfaces", Rect2i())
	var binding := rig.editor.terrain.layer_binding()
	var n := rig.doc.sample_count() * CHANNELS
	var index := binding.index_image("paint_index_map")
	var weight := binding.index_image("paint_weight_map")
	assert_true(index.get_data() == planes.slice(0, n), what + ": the paint index map")
	assert_true(weight.get_data() == planes.slice(n), what + ": the paint weight map")
	var view := MapDocument.new()
	view.size_cells = rig.doc.size_cells
	view.cell_size_m = rig.doc.cell_size_m
	view.sample_spacing_m = rig.doc.sample_spacing_m
	view.biome_slots = rig.doc.biome_slots
	view.biome_density = rig.doc.biome_density
	view.surface_ids = rig.doc.surface_ids
	view.surface_weights = planes
	var grid := Rect2i(0, 0, rig.doc.samples_x(), rig.doc.samples_z())
	var tint := GroundBroadTint.tint_plane(view, binding.biome_tints, binding.paint_tints, grid)
	assert_true(
		binding.tint_mirror.get_data() == tint.to_byte_array(), what + ": the broad tint mirror"
	)


func test_zone_maps_from_a_block_equal_a_whole_build() -> void:
	var doc := MapDocument.new()
	doc.heights.resize(doc.sample_count())
	doc.surface_ids = PackedStringArray(["dirt_road_packed", "cobblestone"])
	var n := doc.sample_count()
	var planes := PackedByteArray()
	planes.resize(n * MapDocument.SURFACE_BYTES)
	doc.surface_weights = planes.duplicate()
	var maps := PainterZoneMaps.new()
	maps.build(doc)
	# The derive's planes after a dab: two surfaces over a patch.
	var sx := doc.samples_x()
	var rect := Rect2i(5, 6, 9, 7)
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var i := z * sx + x
			planes[i * CHANNELS] = 0
			planes[n * CHANNELS + i * CHANNELS] = 200
			planes[i * CHANNELS + 1] = 1
			planes[n * CHANNELS + i * CHANNELS + 1] = (x * 31 + z * 7) % 56
	var grid := Rect2i(0, 0, sx, doc.samples_z())
	var source := func(r: Rect2i) -> PackedByteArray:
		return SurfaceStroke.read_block(doc, planes, r if r.has_area() else grid)
	assert_true(maps.update_from(doc, rect, source), "a block updates the rect")
	assert_false(maps.building(), "on this thread")
	var want := MapDocument.new()
	want.heights = doc.heights
	want.surface_ids = doc.surface_ids
	want.surface_weights = planes
	var fresh := PainterZoneMaps.new()
	fresh.build(want)
	assert_true(maps.zone.get_data() == fresh.zone.get_data(), "the zone map equals a whole build")
	assert_eq(doc.surface_weights.count(0), doc.surface_weights.size(), "the document is not read")
