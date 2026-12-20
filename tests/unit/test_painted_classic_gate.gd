extends GutTest

## Painted-mode Classic pipeline gate: verifies that AuthoredTerrain defers Classic PBR ground
## layers, GroundLookBake and GroundClipmap when built with painted_only = true, that
## AuthoredScatter skips Classic GLB MultiMeshes (and non-bush GLB loads) for mapped trees while
## keeping rows intact, that authoring paint edits work cleanly under painted_only, and that
## live Painted <-> Classic switching lazily materializes and releases both cleanly.


func _make_doc() -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(10, 10), "forest_floor_leaf_litter", "test", 7)
	doc.biome_ids = PackedStringArray(["temperate_forest_summer_s1"])
	doc.biome_slots.fill(1)
	doc.biome_density.fill(200)
	return doc


func _row(x: float, y: float, z: float, scale: float = 1.0) -> PackedFloat32Array:
	return PackedFloat32Array([x, y, z, 0.0, 0.0, 0.0, 1.0, scale, scale, scale])


func test_render_style_is_painted_level_and_tree_species_kind() -> void:
	var saved_choice := RenderStyle.choice
	RenderStyle.choice = RenderStyle.CHOICE_PAINTED
	var outdoor := LevelData.new()
	outdoor.environment_preset = "outdoor_day"
	assert_true(RenderStyle.is_painted_level(outdoor), "outdoor day resolves to Painted")
	var indoor := LevelData.new()
	indoor.environment_preset = "indoor_neutral"
	assert_false(RenderStyle.is_painted_level(indoor), "indoor_neutral falls back to Classic")
	RenderStyle.choice = RenderStyle.CHOICE_CLASSIC
	assert_false(RenderStyle.is_painted_level(outdoor), "Classic choice resolves to Classic")
	var enclosed := LevelData.new()
	enclosed.look = RenderStyle.enclosed_look()
	assert_true(RenderStyle.is_painted_level(enclosed), "enclosed look stays Painted")
	RenderStyle.choice = saved_choice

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
		"grass stays Classic GLB (kind 0)"
	)


func test_terrain_painted_only_defers_classic_ground_and_lazily_materializes() -> void:
	var doc := _make_doc()
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, false, {}, true)
	add_child_autofree(terrain)

	assert_true(terrain.is_painted_ground(), "terrain starts in painted_only mode")
	assert_eq(terrain.ground_layers().size(), 0, "no Classic ground layers bound while Painted")
	assert_null(
		terrain.get_material().get_shader_parameter("layer_albedo_array"),
		"Classic albedo Texture2DArray is not allocated"
	)
	assert_null(terrain.ground_look(), "GroundLookBake is not created while Painted")
	assert_null(GroundClipmap.of(terrain), "GroundClipmap is not attached while Painted")

	# Brush region edits still emit ground_edited for Painted zone maps without building layers,
	# and held_surfaces callback survives Classic materialization and release.
	var held_probe := func(_r: Rect2i) -> PackedByteArray: return PackedByteArray()
	terrain.layer_binding().held_surfaces = held_probe
	var edited_rects: Array[Rect2i] = []
	terrain.ground_edited.connect(func(r: Rect2i) -> void: edited_rects.append(r))
	terrain.update_ground_region(Rect2i(1, 1, 4, 4))
	assert_eq(edited_rects.size(), 1, "ground_edited still emitted under painted_only")
	assert_eq(terrain.ground_layers().size(), 0, "edit did not build Classic layers")
	assert_false(
		terrain.layer_binding().update_paint_block(Rect2i(1, 1, 2, 2), PackedByteArray()),
		"update_paint_block returns false cleanly while Classic index maps are deferred"
	)

	# Switching to Classic lazily builds GroundLayerBinding, skirt tables and GroundLookBake.
	terrain.set_painted_only(false)
	assert_false(terrain.is_painted_ground(), "terrain left painted_only mode")
	assert_gt(terrain.ground_layers().size(), 0, "Classic ground layers lazily bound")
	assert_eq(
		terrain.layer_binding().held_surfaces,
		held_probe,
		"held_surfaces callback preserved across Classic materialization"
	)
	assert_not_null(
		terrain.get_material().get_shader_parameter("layer_albedo_array"),
		"Classic albedo Texture2DArray bound on switch to Classic"
	)
	assert_not_null(
		terrain.get_skirt_material().get_shader_parameter("layer_albedo_array"),
		"skirt material synced with Classic layer arrays"
	)
	if GroundLookBake.has_look(doc, PaletteLibrary.DEFAULT_ROOT):
		assert_not_null(terrain.ground_look(), "GroundLookBake lazily created for looked biome")

	# Switching back to Painted releases Classic arrays, scalar flags and GroundLookBake.
	terrain.set_painted_only(true)
	assert_true(terrain.is_painted_ground(), "terrain returned to painted_only mode")
	assert_eq(terrain.ground_layers().size(), 0, "Classic layers cleared on return to Painted")
	assert_eq(
		terrain.layer_binding().held_surfaces,
		held_probe,
		"held_surfaces callback preserved across Classic release"
	)
	assert_null(
		terrain.get_material().get_shader_parameter("layer_albedo_array"),
		"Classic albedo Texture2DArray released"
	)
	assert_eq(
		int(terrain.get_material().get_shader_parameter("look_present")),
		0,
		"look_present scalar cleared on release"
	)
	assert_null(terrain.ground_look(), "GroundLookBake freed on return to Painted")


func test_scatter_skip_mapped_trees_keeps_rows_and_materializes_on_classic() -> void:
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
	scatter.skip_mapped_trees = true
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
	assert_false(resolved.has(oak), "grown tree GLB skipped while Painted")
	assert_true(resolved.has(bush), "bush species mesh resolved for PainterTreeBush AABB")
	assert_true(resolved.has(grass), "grass species resolved")

	# Switching to Classic lazily resolves oak and builds Classic MultiMeshes for oak and bush.
	scatter.set_skip_mapped_trees(false)
	assert_not_null(scatter.get_cell_node(cell, oak), "oak Classic MultiMesh built on switch")
	assert_not_null(scatter.get_cell_node(cell, bush), "bush Classic MultiMesh built on switch")
	assert_true(scatter.resolved_species().has(oak), "oak species resolved on Classic switch")

	# Switching back to Painted drops Classic MultiMesh nodes for mapped species, keeping rows.
	scatter.set_skip_mapped_trees(true)
	assert_null(scatter.get_cell_node(cell, oak), "oak Classic MultiMesh dropped")
	assert_null(scatter.get_cell_node(cell, bush), "bush Classic MultiMesh dropped")
	assert_not_null(scatter.get_cell_node(cell, grass), "grass MultiMesh preserved")
	assert_true(scatter.rows_by_asset().has(oak), "oak rows preserved after drop")
