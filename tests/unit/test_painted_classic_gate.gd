extends GutTest

## Painted-always terrain and scatter pipeline: verifies that AuthoredTerrain defaults to Painted
## (zero Classic PBR ground layers, GroundLookBake, or Classic GroundClipmap), that AuthoredScatter
## skips Classic GLB MultiMeshes (and grown-tree GLB loads) for mapped trees while keeping rows
## intact, that authoring paint edits work cleanly, and that NewMapDialog / StructureTool never
## prebake Classic surface maps.


func _make_doc() -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(10, 10), "forest_floor_leaf_litter", "test", 7)
	doc.biome_ids = PackedStringArray(["temperate_forest_summer_s1"])
	doc.biome_slots.fill(1)
	doc.biome_density.fill(200)
	return doc


func _row(x: float, y: float, z: float, scale: float = 1.0) -> PackedFloat32Array:
	return PackedFloat32Array([x, y, z, 0.0, 0.0, 0.0, 1.0, scale, scale, scale])


func test_render_style_tree_species_kind_and_indoor_presets() -> void:
	for preset: String in ["indoor_neutral", "dungeon_dark", "dungeon_crypt", "cave", "tavern"]:
		var drawn := RenderStyle.resolve({}, preset)
		assert_eq(
			drawn["mood"], RenderStyle.ENCLOSED_MOOD, "%s resolves to enclosed_provisional" % preset
		)
	assert_eq(
		RenderStyle.tree_species_kind("temperate_forest_summer_s1_Tree_Oak_v0"),
		1,
		"grown tree is kind 1 (skip GLB + MultiMesh)"
	)
	assert_eq(
		RenderStyle.tree_species_kind("temperate_forest_summer_s1_Bush_BerryBush_v0"),
		2,
		"bush is kind 2 (keep mesh AABB, skip MultiMesh)"
	)
	assert_eq(
		RenderStyle.tree_species_kind("temperate_forest_summer_s1_Grass_Grass_v0"),
		0,
		"grass stays GLB MultiMesh (kind 0)"
	)


func test_terrain_defaults_to_painted_with_no_classic_layers_or_look_bake() -> void:
	var doc := _make_doc()
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, false, {})
	add_child_autofree(terrain)

	assert_true(terrain.is_painted_ground(), "terrain defaults to Painted ground")
	assert_eq(terrain.ground_layers().size(), 0, "no Classic ground layers bound")
	assert_null(
		terrain.get_material().get_shader_parameter("layer_albedo_array"),
		"Classic albedo Texture2DArray is not allocated"
	)
	assert_null(terrain.ground_look(), "GroundLookBake is not created")
	assert_null(GroundClipmap.of(terrain), "Classic GroundClipmap is not attached")

	# Brush region edits still emit ground_edited for Painted zone maps without building layers.
	var edited_rects: Array[Rect2i] = []
	terrain.ground_edited.connect(func(r: Rect2i) -> void: edited_rects.append(r))
	terrain.update_ground_region(Rect2i(1, 1, 4, 4))
	assert_eq(edited_rects.size(), 1, "ground_edited still emitted")
	assert_eq(terrain.ground_layers().size(), 0, "edit did not build Classic layers")
	assert_false(
		terrain.layer_binding().update_paint_block(Rect2i(1, 1, 2, 2), PackedByteArray()),
		"update_paint_block returns false cleanly while Classic index maps are absent"
	)


func test_scatter_always_skips_mapped_trees_while_keeping_rows_and_bush_aabb() -> void:
	var oak := ""
	var bush := ""
	var grass := ""
	for rule in PaletteLibrary.species("temperate_forest_summer_s1", PaletteLibrary.DEFAULT_ROOT):
		for aid: String in rule.get("assets", []):
			var kind := RenderStyle.tree_species_kind(aid)
			if kind == 1 and oak.is_empty():
				oak = aid
			elif kind == 2 and bush.is_empty():
				bush = aid
			elif kind == 0 and aid.contains("Grass") and grass.is_empty():
				grass = aid
	assert_ne(oak, "", "found a mapped grown tree in core palette")
	assert_ne(bush, "", "found a mapped bush in core palette")
	assert_ne(grass, "", "found an unmapped grass in core palette")

	var scatter := AuthoredScatter.create(PaletteLibrary.DEFAULT_ROOT)
	scatter.grow_seconds = 0.0
	scatter.warm_pipelines = false
	add_child_autofree(scatter)

	var cell := Vector2i(0, 0)
	scatter.set_cells(
		{cell: {oak: _row(1.0, 0.0, 1.0), bush: _row(2.0, 0.0, 2.0), grass: _row(3.0, 0.0, 3.0)}},
		false
	)

	# All rows stay in _cells for saving and PainterTrees.
	var saved := scatter.rows_by_asset()
	assert_true(saved.has(oak), "grown tree rows kept")
	assert_true(saved.has(bush), "bush rows kept")
	assert_true(saved.has(grass), "grass rows kept")

	# Mapped trees and bushes have NO Classic MultiMesh nodes; grass DOES.
	assert_null(scatter.get_cell_node(cell, oak), "no Classic MultiMesh for grown tree")
	assert_null(scatter.get_cell_node(cell, bush), "no Classic MultiMesh for bush")
	assert_not_null(scatter.get_cell_node(cell, grass), "grass still gets its MultiMesh")

	# Grown tree GLB was never resolved, while bush mesh stayed resolved for AABB.
	var resolved := scatter.resolved_species()
	assert_false(resolved.has(oak), "grown tree GLB skipped")
	assert_true(resolved.has(bush), "bush species mesh resolved for PainterTreeBush AABB")
	assert_true(resolved.has(grass), "grass species resolved")


func test_warm_species_skips_mapped_trees_under_brush_stroke() -> void:
	var oak := ""
	var bush := ""
	var grass := ""
	for rule in PaletteLibrary.species("temperate_forest_summer_s1", PaletteLibrary.DEFAULT_ROOT):
		for aid: String in rule.get("assets", []):
			var kind := RenderStyle.tree_species_kind(aid)
			if kind == 1 and oak.is_empty():
				oak = aid
			elif kind == 2 and bush.is_empty():
				bush = aid
			elif kind == 0 and aid.contains("Grass") and grass.is_empty():
				grass = aid
	assert_ne(oak, "")
	assert_ne(bush, "")
	assert_ne(grass, "")

	var scatter := AuthoredScatter.create(PaletteLibrary.DEFAULT_ROOT)
	scatter.grow_seconds = 0.0
	scatter.warm_pipelines = false
	add_child_autofree(scatter)

	# SPECIES_PER_FRAME resolves one species per call; three calls drain bush + grass while oak
	# stays skipped and never wastes a frame budget slot or loads its GLB.
	scatter._finished.append({"needs": [oak, bush, grass]})
	for _i in 3:
		scatter._warm_species()
	var resolved := scatter.resolved_species()
	assert_false(resolved.has(oak), "_warm_species skips grown tree GLB load")
	assert_true(resolved.has(bush), "_warm_species keeps bush mesh resolved for AABB")
	assert_true(resolved.has(grass), "_warm_species resolves unmapped grass")
	assert_true(
		scatter.species_ready([oak, bush, grass]),
		"species_ready passes without resolving skipped grown tree"
	)
	assert_eq(scatter._mapped_tree_kind(oak), 1, "grown tree gated out of _warm_resolved")
	assert_eq(scatter._mapped_tree_kind(bush), 2, "bush gated out of _warm_resolved")
	assert_eq(scatter._mapped_tree_kind(grass), 0, "grass remains eligible for _warm_resolved")
	scatter._warm_resolved()


func _wait_prebake_lane() -> void:
	var frames := 0
	while SurfaceStore.is_prebaking() and frames < 1200:
		await wait_process_frames(1)
		frames += 1


func test_dialog_and_structure_tool_never_call_surface_store_prebake() -> void:
	var scratch_cache := "user://test_painted_classic_gate_cache"
	var saved_cache := SurfaceCache.root
	await _wait_prebake_lane()
	SurfaceCache.root = scratch_cache
	SurfaceStore.clear_memory()
	SurfaceStore.reset_stats()

	# 1. StructureTool.warm_ahead() warms thumbnails only, never Classic surface prebakes.
	StructureTool.warm_ahead()
	assert_false(SurfaceStore.is_prebaking(), "StructureTool.warm_ahead never prebakes surfaces")

	# 2. NewMapDialog never prebakes Classic ground maps on open or biome selection.
	var dialog_scene: PackedScene = load("res://scenes/states/authoring/new_map_dialog.tscn")
	var dialog: NewMapDialog = dialog_scene.instantiate()
	add_child_autofree(dialog)
	await wait_process_frames(3)
	assert_false(SurfaceStore.is_prebaking(), "NewMapDialog never prebakes ground on open")
	var enclosed := NewMapDialog.enclosed_biomes(PaletteLibrary.DEFAULT_ROOT)
	if not enclosed.is_empty():
		dialog._on_biome_selected(StringName(String(enclosed[0]["id"])))
		await wait_process_frames(3)
		assert_false(
			SurfaceStore.is_prebaking(), "NewMapDialog never prebakes ground on biome select"
		)

	SurfaceStore.clear_memory()
	await _wait_prebake_lane()
	SurfaceCache.remove_library(LibraryContracts.CORE_ID)
	DirAccess.remove_absolute(scratch_cache)
	SurfaceCache.root = saved_cache
	SurfaceStore.clear_memory()
	SurfaceStore.reset_stats()
