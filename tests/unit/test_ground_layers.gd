extends GutTest

## The index ground's binding on a real terrain (GroundLayerBinding): the layer list with the
## base first, the routing rows, the index maps as the document's bytes, partial updates of the
## broad tint, and that updates never replace the material. The tint is checked on its CPU mirror.
## Also tests GroundLayers.biome_coverage().

const BIRCH := "birch_woodland_summer_s1"
const FOREST := "temperate_forest_summer_s1"
const TAIGA := "boreal_taiga_summer_s1"
const ALPINE := "alpine_meadow_summer_s1"
const SAVANNA := "savanna_summer_s1"
const BADLANDS := "rocky_badlands_summer_s1"


func before_all() -> void:
	PaletteLibrary.clear_cache()


func after_all() -> void:
	PaletteLibrary.clear_cache()


func _doc(base: String, biomes: Array) -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(20, 20), base, "test", 11)
	doc.biome_ids = PackedStringArray(biomes)
	var zeros := PackedByteArray()
	zeros.resize(doc.sample_count())
	doc.biome_slots = zeros
	doc.biome_density = zeros.duplicate()
	return doc


func _paint_biome(doc: MapDocument, rect: Rect2i, slot: int, density: int) -> void:
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var i := doc.sample_index(x, z)
			doc.biome_slots[i] = slot
			doc.biome_density[i] = density


func _paint_surface(doc: MapDocument, surface: String, rect: Rect2i, weight: int) -> void:
	var slot := doc.ensure_surface(surface)
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			doc.set_surface_weight(doc.sample_index(x, z), slot, weight)


## The broad tint's weight at sample (x, z) (the CPU mirror's alpha).
func _tint_weight(terrain: AuthoredTerrain, x: int, z: int) -> float:
	return terrain.get_broad_tint().get_pixel(x, z).a


func _terrain(doc: MapDocument) -> AuthoredTerrain:
	# shortcut: Classic ground layers test kept until Wave 3 deletes Classic ground.
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	add_child_autofree(terrain)
	return terrain


func test_terrain_binds_the_table_and_its_routing() -> void:
	var doc := _doc("grass", [FOREST, ALPINE])
	_paint_biome(doc, Rect2i(0, 0, 30, 30), 1, 255)
	_paint_biome(doc, Rect2i(40, 40, 30, 30), 2, 255)
	_paint_surface(doc, "cobblestone", Rect2i(60, 0, 20, 5), 255)
	var terrain := _terrain(doc)
	var layers := terrain.ground_layers()
	# The index ground: the base is layer 0, then painted surfaces, then the biomes'.
	assert_eq(layers[0], "grass", "the base first")
	assert_eq(layers[1], "cobblestone", "then the painted surfaces")
	for surface in ["forest_floor", "grass_alpine", "cliff", "cliff_basalt", "gravel"]:
		assert_true(layers.has(surface), "%s has a layer" % surface)
	var material := terrain.get_material()
	var albedo: Texture2DArray = material.get_shader_parameter("layer_albedo_array")
	assert_eq(albedo.get_layers(), GroundLayers.capacity(layers.size()))
	assert_eq((material.get_shader_parameter("layer_tile_m") as PackedFloat32Array).size(), 64)
	var paint_layer: PackedInt32Array = material.get_shader_parameter("paint_layer")
	assert_eq(paint_layer[0], 1, "document surface 0 draws as layer 1")
	var flags: PackedInt32Array = material.get_shader_parameter("layer_flags")
	assert_eq(flags[layers.find("cliff")], GroundLayers.FLAG_CLIFF)
	assert_eq(flags[1], GroundLayers.FLAG_BUILT)
	# Rows by biome slot: (ground, cliff, scree, bed); row 0 the base.
	var rules: PackedInt32Array = material.get_shader_parameter("biome_rules")
	assert_eq(layers[rules[2 * 4 + 1]], "cliff_basalt", "alpine ground dressed with basalt")
	assert_eq(layers[rules[1]], "cliff", "grass (the base) dressed like the wetland: cliff")
	assert_eq(rules[0], GroundLayerBinding.AS_BASE, "row 0 draws as the base")
	assert_eq(layers[rules[1 * 4]], "forest_floor", "the forest's ground")
	var binding := terrain.layer_binding()
	var index := binding.index_image("paint_index_map").get_data()
	assert_eq(index, doc.surface_plane(MapDocument.SURFACE_INDEX_PLANE), "the document's bytes")
	assert_not_null(binding.index_texture("paint_index_map"), "bound as a texture")
	var slots := binding.index_image("biome_slots_map").get_data()
	assert_eq(slots, doc.biome_slots, "uploaded verbatim")
	assert_eq(material.get_shader_parameter("biome_present"), 1)
	assert_eq(material.get_shader_parameter("paint_present"), 1)
	var trample := GroundBroadTint.TRAMPLE_WEIGHT
	assert_almost_eq(_tint_weight(terrain, 70, 2), trample, 1e-6, "a trampled path tints")
	assert_almost_eq(_tint_weight(terrain, 10, 10), 1.0, 1e-6, "the forest's ground tints")
	assert_engine_error(0, "every accent drawn")


func test_partial_update_touches_only_the_rect_and_matches_full() -> void:
	var doc := _doc("grass", [FOREST, TAIGA])
	_paint_biome(doc, Rect2i(0, 0, 40, 40), 1, 180)
	_paint_surface(doc, "flagstone", Rect2i(0, 0, 2, 2), 255)
	var terrain := _terrain(doc)
	var before := terrain.get_broad_tint().get_data()
	var texture := terrain.get_broad_texture()
	var rect := Rect2i(20, 20, 13, 13)
	_paint_biome(doc, Rect2i(25, 25, 20, 20), 2, 255)
	_paint_biome(doc, Rect2i(80, 80, 5, 5), 1, 90)
	_paint_surface(doc, "flagstone", Rect2i(30, 30, 3, 3), 128)
	terrain.update_ground_region(rect)
	assert_eq(terrain.get_broad_texture(), texture, "the map is updated in place")
	var fresh := _terrain(doc)
	var after := terrain.get_broad_tint().get_data()
	var full := fresh.get_broad_tint().get_data()
	var inside_ok := true
	var outside_ok := true
	var bytes := GroundBroadTint.CHANNELS * 4
	for z in doc.samples_z():
		for x in doc.samples_x():
			var o := (z * doc.samples_x() + x) * bytes
			if rect.has_point(Vector2i(x, z)):
				inside_ok = inside_ok and after.slice(o, o + bytes) == full.slice(o, o + bytes)
			else:
				outside_ok = outside_ok and after.slice(o, o + bytes) == before.slice(o, o + bytes)
	assert_true(inside_ok, "the rect matches a full recompute")
	assert_true(outside_ok, "nothing outside the rect changed")
	# The index maps are the document's, whole, after any update.
	var weights := terrain.layer_binding().index_image("paint_weight_map")
	assert_eq(weights.get_data(), doc.surface_plane(MapDocument.SURFACE_WEIGHT_PLANE))
	var density := terrain.layer_binding().index_image("biome_density_map")
	assert_eq(density.get_data(), doc.biome_density, "even outside the rect")
	terrain.update_ground_region(Rect2i(-10, -10, 1000, 1000))
	assert_eq(terrain.get_broad_tint().get_data(), fresh.get_broad_tint().get_data())
	assert_engine_error(0, "every accent drawn")


func test_new_biome_or_surface_mid_session_keeps_every_slot() -> void:
	var doc := _doc("grass", [FOREST])
	_paint_biome(doc, Rect2i(0, 0, 10, 10), 1, 255)
	var terrain := _terrain(doc)
	var material := terrain.get_material()
	var albedo: Texture2DArray = material.get_shader_parameter("layer_albedo_array")
	var index: Texture2D = material.get_shader_parameter("paint_index_map")
	var first := terrain.ground_layers()
	doc.biome_ids.append(TAIGA)
	_paint_biome(doc, Rect2i(50, 50, 30, 30), 2, 255)
	terrain.update_ground_region(Rect2i(50, 50, 30, 30))
	_paint_surface(doc, "planks", Rect2i(5, 60, 5, 5), 255)
	terrain.update_ground_region(Rect2i(5, 60, 5, 5))
	var now := terrain.ground_layers()
	# Every layer stays put (painting never rebinds); the new surfaces append, and within the
	# arrays' capacity they go in as new layers of the same textures.
	assert_eq(now.slice(0, first.size()), first, "every layer kept")
	assert_true(now.find("pine_duff") >= first.size(), "the taiga's ground appended")
	assert_true(now.find("planks") >= first.size(), "the planks appended")
	assert_engine_error(0, "every accent drawn")
	assert_eq(terrain.get_material(), material, "same material")
	assert_eq(material.get_shader_parameter("layer_albedo_array"), albedo, "same layer arrays")
	assert_eq(material.get_shader_parameter("paint_index_map"), index, "same index texture")
	var planks: Color = terrain.layer_binding().paint_tints[doc.surface_ids.find("planks")]
	assert_gt(planks.a, 0.0, "planks are built: a trodden fringe")
	assert_almost_eq(_tint_weight(terrain, 60, 60), 1.0, 1e-6, "the taiga tints")
	assert_almost_eq(_tint_weight(terrain, 6, 61), planks.a, 1e-6, "the planks tint")
	for cell in terrain.chunk_cells():
		assert_eq(terrain.get_chunk(cell).mesh.surface_get_material(0), material)


func test_six_biomes_draw_every_surface_without_a_warning() -> void:
	# Grass base; six biomes with distinct grounds plus their rock, scree and accents: the
	# eight-slot table overflows on this set (ten warnings); the index ground draws them all.
	var biomes := [FOREST, TAIGA, ALPINE, BADLANDS, SAVANNA, BIRCH]
	var doc := _doc("grass", biomes)
	for index in biomes.size():
		_paint_biome(doc, Rect2i((index % 5) * 20, (index / 5) * 40, 20, 20), index + 1, 255)
	_paint_surface(doc, "cobblestone", Rect2i(0, 100, 5, 5), 255)
	_paint_surface(doc, "flagstone", Rect2i(10, 100, 5, 5), 255)
	var terrain := _terrain(doc)
	doc.biome_ids.append("wetland_riparian_summer_s1")
	terrain.update_ground_region(Rect2i(0, 0, 40, 40))
	# The ship palette zones five of these (forest, alpine, savanna, birch, wetland): the bake has
	# four look slots, so the wetland, listed last, draws today's ground with the one warning.
	# Nothing else warns: no surface falls back, no accent drops.
	assert_engine_error(1, "only GroundLookBake's fifth-look warning")
	var layers := terrain.ground_layers()
	assert_eq(layers[1], "cobblestone", "painted surfaces keep their layers")
	assert_eq(layers[2], "flagstone")
	var binding := terrain.layer_binding()
	assert_false(binding.overflowed())
	for surface in ["grass_birch", "cliff_basalt", "cliff_sandstone", "gravel_sandstone"]:
		assert_true(layers.has(surface), "%s drawn as itself" % surface)


func test_broad_textures_follow_the_weights() -> void:
	var doc := _doc("grass", [FOREST])
	var terrain := _terrain(doc)
	var broad := terrain.get_broad_texture()
	var material := terrain.get_material()
	assert_eq(material.get_shader_parameter("broad_tint_map"), broad)
	assert_eq(material.get_shader_parameter("broad_present"), 1, "the forest is a tint")
	_paint_biome(doc, Rect2i(0, 0, 40, 40), 1, 255)
	terrain.update_ground_region(Rect2i(0, 0, 40, 40))
	assert_eq(material.get_shader_parameter("broad_tint_map"), broad, "in place")
	var expected := GroundBroadTint.broad_image(terrain.get_broad_tint())
	assert_eq(expected.get_format(), Image.FORMAT_RGBAH)
	assert_eq(broad.get_format(), Image.FORMAT_RGBAH)
	assert_gt(expected.get_pixel(1, 1).a, 0.9, "the painted corner reads broad")
	var f := GroundBroadTint.BROAD_FACTOR
	assert_eq(GroundBroadTint.broad_size(Vector2i(10 * f + 1, 3 * f)), Vector2i(11, 3))
	assert_eq(GroundBroadTint.broad_size(Vector2i(3, 3)), Vector2i.ONE, "never empty")


func test_biome_coverage_sums_density_per_biome() -> void:
	var slots := PackedByteArray([1, 1, 2, 2, 2, 3, 0])
	var density := PackedByteArray([255, 255, 100, 100, 100, 255, 255])
	assert_eq(GroundLayers.biome_coverage(slots, density, 3), PackedInt64Array([510, 300, 255]))
