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


func test_warm_species_skips_mapped_trees_under_painted_brush_stroke() -> void:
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
	scatter.skip_mapped_trees = true
	add_child_autofree(scatter)

	# Simulate a finished authoring brush job needing oak (kind 1), bush (kind 2) and grass (0).
	# SPECIES_PER_FRAME resolves one species per call; three calls drain bush + grass while oak
	# stays skipped and never wastes a frame budget slot or loads its GLB.
	scatter._finished.append({"needs": [oak, bush, grass]})
	for _i in 3:
		scatter._warm_species()
	var resolved := scatter.resolved_species()
	assert_false(resolved.has(oak), "_warm_species skips grown tree GLB load under Painted")
	assert_true(resolved.has(bush), "_warm_species keeps bush mesh resolved for AABB")
	assert_true(resolved.has(grass), "_warm_species resolves unmapped grass")
	assert_true(
		scatter.species_ready([oak, bush, grass]),
		"species_ready passes without resolving skipped grown tree"
	)
	assert_eq(scatter._mapped_tree_kind(oak), 1, "grown tree gated out of _warm_resolved")
	assert_eq(scatter._mapped_tree_kind(bush), 2, "bush gated out of _warm_resolved while Painted")
	assert_eq(scatter._mapped_tree_kind(grass), 0, "grass remains eligible for _warm_resolved")
	scatter._warm_resolved()


func test_switching_to_classic_emits_species_added_for_cached_bushes_and_clears_touched() -> void:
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
	scatter.skip_mapped_trees = true
	add_child_autofree(scatter)

	# Place bush across two cells so we verify species_added fires once per species, not per cell.
	(
		scatter
		. set_cells(
			{
				Vector2i(0, 0):
				{oak: _row(1.0, 0.0, 1.0), bush: _row(2.0, 0.0, 2.0), grass: _row(3.0, 0.0, 3.0)},
				Vector2i(1, 0): {bush: _row(12.0, 0.0, 2.0)},
			},
			false
		)
	)
	var bush_mats := scatter.species_materials(bush)
	assert_gt(bush_mats.size(), 0, "bush species has wind materials while cached under Painted")

	var emitted_counts := {}
	scatter.species_added.connect(
		func(materials: Array[ShaderMaterial]) -> void:
			for mat: ShaderMaterial in materials:
				var id := mat.get_instance_id()
				emitted_counts[id] = int(emitted_counts.get(id, 0)) + 1
	)
	scatter.set_skip_mapped_trees(false)
	for mat: ShaderMaterial in bush_mats:
		assert_eq(
			int(emitted_counts.get(mat.get_instance_id(), 0)),
			1,
			"cached bush material emitted via species_added exactly once on Classic switch"
		)
	var oak_mats := scatter.species_materials(oak)
	assert_gt(oak_mats.size(), 0, "oak resolved wind materials on Classic switch")
	for mat: ShaderMaterial in oak_mats:
		assert_eq(
			int(emitted_counts.get(mat.get_instance_id(), 0)),
			1,
			"newly resolved oak material emitted via species_added once on Classic switch"
		)
	assert_true(
		scatter._touched.is_empty(), "set_skip_mapped_trees(false) leaves no stale _touched entries"
	)


func test_ground_look_bake_unbinds_grass_on_classic_to_painted_and_round_trip() -> void:
	var biome_id := "grassland_meadow_summer_s1"
	var biome := PaletteLibrary.biome(biome_id, PaletteLibrary.DEFAULT_ROOT)
	assert_false(
		PaletteLibrary.ground_look(biome_id, PaletteLibrary.DEFAULT_ROOT).is_empty(),
		"grassland_meadow_summer_s1 carries a ground_look"
	)
	var grass_asset := ""
	for rule: Dictionary in biome.get("species", []):
		if (
			String(rule.get("kind", "")) == GroundLookBake.GRASS_KIND
			and not rule.get("keep_color", false)
		):
			var assets: Array = rule.get("assets", [])
			if not assets.is_empty():
				grass_asset = str(assets[0])
				break
	assert_ne(grass_asset, "", "found a grass species for grassland_meadow")

	var doc := MapDocument.create_flat(
		Vector2i(10, 10), String(biome.ground_surface), "look_unbind", 9
	)
	doc.biome_ids = PackedStringArray([biome_id])
	doc.biome_slots.fill(1)
	doc.biome_density.fill(200)

	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var scatter := AuthoredScatter.create(PaletteLibrary.DEFAULT_ROOT)
	scatter.name = "AuthoredScatter"
	scatter.grow_seconds = 0.0
	scatter.warm_pipelines = false
	map.add_child(scatter)
	scatter.set_cells({Vector2i(0, 0): {grass_asset: _row(1.0, 0.0, 1.0)}}, false)
	var grass_mats := scatter.species_materials(grass_asset)
	assert_gt(grass_mats.size(), 0, "grass species has wind materials")

	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, false, {}, false)
	map.add_child(terrain)
	var look := terrain.ground_look()
	assert_not_null(look, "Classic terrain creates GroundLookBake for looked biome")
	look._on_baked()
	for mat: ShaderMaterial in grass_mats:
		assert_gt(
			float(mat.get_shader_parameter("zone_tuft_strength")),
			0.0,
			"Classic GroundLookBake binds zone_tuft_strength > 0 on grass"
		)
		assert_not_null(
			mat.get_shader_parameter("light_field_tex"),
			"Classic GroundLookBake binds light_field_tex on grass"
		)

	# Switching Classic -> Painted must unbind grass before freeing _look_bake.
	terrain.set_painted_only(true)
	assert_null(terrain.ground_look(), "GroundLookBake freed on Classic -> Painted")
	for mat: ShaderMaterial in grass_mats:
		assert_eq(
			float(mat.get_shader_parameter("zone_tuft_strength")),
			0.0,
			"zone_tuft_strength cleared on Classic -> Painted"
		)
		assert_null(
			mat.get_shader_parameter("light_field_tex"),
			"light_field_tex cleared (no freed ViewportTexture) on Classic -> Painted"
		)

	# Round-trip back to Classic rebinds fresh look cleanly, and build() unbinds cleanly too.
	terrain.set_painted_only(false)
	var look2 := terrain.ground_look()
	assert_not_null(look2, "Painted -> Classic creates fresh GroundLookBake")
	look2._on_baked()
	for mat: ShaderMaterial in grass_mats:
		assert_gt(
			float(mat.get_shader_parameter("zone_tuft_strength")),
			0.0,
			"rebound zone_tuft_strength > 0 on round-trip to Classic"
		)
		assert_not_null(
			mat.get_shader_parameter("light_field_tex"),
			"rebound fresh light_field_tex on round-trip to Classic"
		)
	terrain.build(doc, PaletteLibrary.DEFAULT_ROOT, false, {}, true)
	for mat: ShaderMaterial in grass_mats:
		assert_eq(
			float(mat.get_shader_parameter("zone_tuft_strength")),
			0.0,
			"AuthoredTerrain.build() clears zone_tuft_strength before freeing old GroundLookBake"
		)
		assert_null(
			mat.get_shader_parameter("light_field_tex"),
			"AuthoredTerrain.build() clears light_field_tex before freeing old GroundLookBake"
		)


func _wait_prebake_lane() -> void:
	var frames := 0
	while SurfaceStore.is_prebaking() and frames < 1200:
		await wait_process_frames(1)
		frames += 1


func test_painted_mode_never_calls_surface_store_prebake_from_dialog_or_structure_warmup() -> void:
	var scratch_cache := "user://test_painted_classic_gate_cache"
	var saved_cache := SurfaceCache.root
	var saved_choice := RenderStyle.choice
	await _wait_prebake_lane()
	SurfaceCache.root = scratch_cache
	SurfaceStore.clear_memory()
	SurfaceStore.reset_stats()

	# 1. StructureWarmup.prebake_surfaces(): zero prebakes in Painted mode (null, painted level,
	#    or enclosed level even when Settings is Classic).
	RenderStyle.choice = RenderStyle.CHOICE_PAINTED
	StructureWarmup.prebake_surfaces()
	assert_false(
		SurfaceStore.is_prebaking(), "StructureWarmup.prebake_surfaces skips prebake under Painted"
	)
	RenderStyle.choice = RenderStyle.CHOICE_MAP
	var painted_level := AuthoringController.new_level()
	StructureWarmup.prebake_surfaces(painted_level)
	assert_false(
		SurfaceStore.is_prebaking(),
		"StructureWarmup.prebake_surfaces skips prebake for Painted level under Map's choice"
	)
	RenderStyle.choice = RenderStyle.CHOICE_CLASSIC
	var enclosed_level := LevelData.new()
	enclosed_level.look = RenderStyle.enclosed_look()
	StructureWarmup.prebake_surfaces(enclosed_level)
	assert_false(
		SurfaceStore.is_prebaking(),
		"StructureWarmup.prebake_surfaces skips prebake for enclosed level even under Classic"
	)

	# 2. NewMapDialog._prebake_ground(): zero prebakes under Painted, Map's choice, or enclosed pick.
	var dialog_scene: PackedScene = load("res://scenes/states/authoring/new_map_dialog.tscn")
	for choice_value: int in [RenderStyle.CHOICE_PAINTED, RenderStyle.CHOICE_MAP]:
		RenderStyle.choice = choice_value
		var dialog: NewMapDialog = dialog_scene.instantiate()
		add_child_autofree(dialog)
		await wait_process_frames(3)
		assert_false(
			SurfaceStore.is_prebaking(),
			"NewMapDialog never prebakes ground under choice %d" % choice_value
		)

	# Enclosed pick under Classic still stays Painted and skips prebake.
	var enclosed := NewMapDialog.enclosed_biomes(PaletteLibrary.DEFAULT_ROOT)
	if not enclosed.is_empty():
		RenderStyle.choice = RenderStyle.CHOICE_PAINTED
		var enclosed_dialog: NewMapDialog = dialog_scene.instantiate()
		add_child_autofree(enclosed_dialog)
		await wait_process_frames(2)
		RenderStyle.choice = RenderStyle.CHOICE_CLASSIC
		enclosed_dialog._on_biome_selected(StringName(String(enclosed[0]["id"])))
		await wait_process_frames(3)
		assert_false(
			SurfaceStore.is_prebaking(),
			"NewMapDialog skips prebake for enclosed pick under Classic"
		)

	# 3. Classic mode still prebakes StructureWarmup planks as expected.
	RenderStyle.choice = RenderStyle.CHOICE_CLASSIC
	SurfaceStore.clear_memory()
	StructureWarmup.prebake_surfaces()
	assert_true(
		SurfaceStore.prebaking(PackedStringArray([LibraryBindings.crossing_planks()])),
		"StructureWarmup.prebake_surfaces still prebakes planks under Classic"
	)

	RenderStyle.choice = saved_choice
	SurfaceStore.clear_memory()
	await _wait_prebake_lane()
	SurfaceCache.remove_library(LibraryContracts.CORE_ID)
	DirAccess.remove_absolute(scratch_cache)
	SurfaceCache.root = saved_cache
	SurfaceStore.clear_memory()
	SurfaceStore.reset_stats()
