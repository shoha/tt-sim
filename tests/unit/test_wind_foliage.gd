extends GutTest

## Unit tests for WindFoliage (utils/wind/wind_foliage.gd) -- the wind-sway shader
## ScatterGlbUtils applies to scattered foliage built by process_scatter_instances() (see
## test_glb_utils_scatter_instances.gd for that feature's own tests). Covers
## classify_category (pure, tested directly against real documented Geoscatter asset
## names -- see terrain-paint's docs/scatter-integration.md) and apply_material's
## per-surface mutation of the Mesh resource itself (confirmed via a real headless
## probe that MultiMeshInstance3D has no set_surface_override_material method at all,
## unlike MeshInstance3D -- see apply_material's own docstring).


func _make_test_texture(color: Color) -> ImageTexture:
	var image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	image.fill(color)
	return ImageTexture.create_from_image(image)


func _make_orm_material(albedo_color: Color) -> ORMMaterial3D:
	var material := ORMMaterial3D.new()
	material.albedo_texture = _make_test_texture(albedo_color)
	material.orm_texture = _make_test_texture(Color.WHITE)
	return material


func _make_two_surface_mesh(material_a: Material, material_b: Material) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(
		[Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0)]
	)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material_a)
	mesh.surface_set_material(1, material_b)
	return mesh


func test_classify_category_denies_rocks_regardless_of_case() -> void:
	assert_eq(WindFoliage.classify_category("Rock_0_000"), "")
	assert_eq(WindFoliage.classify_category("BOULDER_Big"), "")
	assert_eq(WindFoliage.classify_category("mossy_stone_slab"), "")


func test_classify_category_matches_tree_keywords() -> void:
	assert_eq(WindFoliage.classify_category("OakTree_01"), "tree")
	assert_eq(WindFoliage.classify_category("Pine_Branch_002"), "tree")


func test_classify_category_defaults_to_grass_for_ambiguous_real_names() -> void:
	# Real Geoscatter Plant Library asset names (see docs/scatter-integration.md) --
	# none contain "grass," "fern," or any other plant-taxonomy keyword, so the
	# default must be a generic sway preset, not "no sway."
	assert_eq(WindFoliage.classify_category("FP_Small_Plants_001"), "grass")
	assert_eq(WindFoliage.classify_category("GS Forest seedlings 01"), "grass")
	assert_eq(WindFoliage.classify_category("GS Nettle 01"), "grass")


func test_get_effective_preset_returns_base_preset_when_no_overrides() -> void:
	var preset := WindFoliage.get_effective_preset("grass", {})
	assert_eq(preset["sway_speed"], WindFoliage.PRESETS["grass"]["sway_speed"])
	assert_eq(preset["sway_amplitude"], WindFoliage.PRESETS["grass"]["sway_amplitude"])


func test_get_effective_preset_applies_matching_category_overrides() -> void:
	var preset := WindFoliage.get_effective_preset(
		"tree", {"tree_sway_speed": 2.5, "tree_sway_amplitude": 0.5}
	)
	assert_eq(preset["sway_speed"], 2.5)
	assert_eq(preset["sway_amplitude"], 0.5)


func test_get_effective_preset_ignores_another_categorys_override_keys() -> void:
	var preset := WindFoliage.get_effective_preset("tree", {"grass_sway_speed": 9.9})
	assert_eq(preset["sway_speed"], WindFoliage.PRESETS["tree"]["sway_speed"])


func test_get_effective_preset_leaves_frequency_fixed() -> void:
	var preset := WindFoliage.get_effective_preset("grass", {"grass_sway_speed": 9.9})
	assert_eq(preset["sway_frequency"], WindFoliage.PRESETS["grass"]["sway_frequency"])


func test_get_effective_preset_returns_empty_dict_for_unknown_category() -> void:
	assert_eq(WindFoliage.get_effective_preset("", {}), {})
	assert_eq(WindFoliage.get_effective_preset("not_a_real_category", {}), {})


func test_apply_material_is_a_noop_for_the_deny_category() -> void:
	var original := _make_orm_material(Color.GREEN)
	var mesh := BoxMesh.new()
	mesh.material = original

	WindFoliage.apply_material(mesh, "")

	assert_eq(mesh.surface_get_material(0), original)


func test_apply_material_replaces_the_surface_material_with_the_wind_shader() -> void:
	var albedo := _make_test_texture(Color.GREEN)
	var material := ORMMaterial3D.new()
	material.albedo_texture = albedo
	var orm := _make_test_texture(Color.WHITE)
	material.orm_texture = orm
	var mesh := BoxMesh.new()
	mesh.material = material

	WindFoliage.apply_material(mesh, "grass")

	var wind_material := mesh.surface_get_material(0) as ShaderMaterial
	assert_not_null(wind_material)
	# Ground cover (grass, not a flower) draws on the lean ground variant
	# (test_wind_foliage_ground.gd); the textures and the preset reach it as on the plain one.
	assert_eq(wind_material.shader, WindFoliage.get_shader_ground())
	assert_eq(wind_material.get_shader_parameter("albedo_texture"), albedo)
	assert_eq(wind_material.get_shader_parameter("orm_texture"), orm)
	var grass_preset: Dictionary = WindFoliage.PRESETS["grass"]
	assert_eq(wind_material.get_shader_parameter("sway_speed"), grass_preset["sway_speed"])
	assert_eq(wind_material.get_shader_parameter("sway_amplitude"), grass_preset["sway_amplitude"])


func test_apply_material_extracts_the_shared_orm_texture_from_a_standard_material3d_source(
) -> void:
	# Regression test: Godot's glTF importer does NOT produce an ORMMaterial3D for
	# terrain-paint's packed R=Occlusion/G=Roughness/B=Metallic bake -- confirmed via a
	# real headless probe against the actual exported GLB (terrain-paint's all.glb,
	# used as map.glb in the "River" level). It instead produces a plain
	# StandardMaterial3D with ao_texture/metallic_texture/roughness_texture all pointing
	# at the SAME shared packed ImageTexture. A `source is ORMMaterial3D` check
	# never fires for this real-world shape, so orm_texture would never be set and the
	# shader would fall back to its solid-white default -- forcing METALLIC to 1.0 for every
	# scattered grass/fern/leaf and killing their diffuse lighting response.
	var albedo := _make_test_texture(Color.GREEN)
	var shared_orm := _make_test_texture(Color.WHITE)
	var material := StandardMaterial3D.new()
	material.albedo_texture = albedo
	material.ao_texture = shared_orm
	material.metallic_texture = shared_orm
	material.roughness_texture = shared_orm
	var mesh := BoxMesh.new()
	mesh.material = material

	WindFoliage.apply_material(mesh, "grass")

	var wind_material := mesh.surface_get_material(0) as ShaderMaterial
	assert_not_null(wind_material)
	assert_eq(wind_material.get_shader_parameter("albedo_texture"), albedo)
	assert_eq(wind_material.get_shader_parameter("orm_texture"), shared_orm)
	assert_true(wind_material.get_shader_parameter("has_orm_texture"))


func _make_colored_surface_mesh(material: Material) -> ArrayMesh:
	# A single triangle with a per-vertex color array, the shape a treecube asset's
	# COLOR_0 takes after glTF import.
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(
		[Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 2, 0)]
	)
	arrays[Mesh.ARRAY_COLOR] = PackedColorArray(
		[Color(0, 0, 0.5), Color(0.2, 1, 0.5), Color(1, 1, 0.5)]
	)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	return mesh


func test_apply_material_enables_vertex_wind_only_when_the_surface_has_colors() -> void:
	# Godot substitutes white for a missing COLOR array, which the shader would read
	# as "full sway everywhere", so the switch must come from the surface format.
	var plain := BoxMesh.new()
	plain.material = _make_orm_material(Color.GREEN)
	WindFoliage.apply_material(plain, "tree")
	var plain_material := plain.surface_get_material(0) as ShaderMaterial
	assert_false(plain_material.get_shader_parameter("use_vertex_wind"))

	var colored := _make_colored_surface_mesh(_make_orm_material(Color.GREEN))
	WindFoliage.apply_material(colored, "tree")
	var colored_material := colored.surface_get_material(0) as ShaderMaterial
	assert_true(colored_material.get_shader_parameter("use_vertex_wind"))


func test_apply_material_sets_mesh_height_for_every_category() -> void:
	# The authored R weight is 0..1; mesh_height rescales it to the meters the legacy
	# height weight used, so the amplitude presets keep their meaning.
	var colored := _make_colored_surface_mesh(_make_orm_material(Color.GREEN))
	WindFoliage.apply_material(colored, "tree")
	var material := colored.surface_get_material(0) as ShaderMaterial
	assert_almost_eq(material.get_shader_parameter("mesh_height"), 2.0, 0.0001)


func test_canopy_part_tells_leaf_cards_from_bark_by_transparency() -> void:
	var bark := _make_orm_material(Color.BROWN)
	var leaves := _make_orm_material(Color.GREEN)
	leaves.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	assert_eq(WindFoliage.canopy_part(bark), WindFoliage.CANOPY_BARK)
	assert_eq(WindFoliage.canopy_part(leaves), WindFoliage.CANOPY_CARD)
	var blended := _make_orm_material(Color.GREEN)
	blended.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	assert_eq(WindFoliage.canopy_part(blended), WindFoliage.CANOPY_CARD)


func test_apply_material_sets_the_canopy_part_on_trees_only() -> void:
	# A treecube tree: opaque bark on surface 0, cutout leaf cards on surface 1.
	var leaves := _make_orm_material(Color.GREEN)
	leaves.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	var tree := _make_two_surface_mesh(_make_orm_material(Color.BROWN), leaves)
	WindFoliage.apply_material(tree, "tree")
	var bark_part: Variant = (tree.surface_get_material(0) as ShaderMaterial).get_shader_parameter(
		"canopy_part"
	)
	var card_part: Variant = (tree.surface_get_material(1) as ShaderMaterial).get_shader_parameter(
		"canopy_part"
	)
	assert_eq(bark_part, WindFoliage.CANOPY_BARK)
	assert_eq(card_part, WindFoliage.CANOPY_CARD)

	var grass_leaves := _make_orm_material(Color.GREEN)
	grass_leaves.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	var grass := _make_two_surface_mesh(_make_orm_material(Color.GREEN), grass_leaves)
	WindFoliage.apply_material(grass, "grass")
	var grass_part: Variant = (
		(grass.surface_get_material(1) as ShaderMaterial).get_shader_parameter("canopy_part")
	)
	assert_true(grass_part == null or int(grass_part) == 0, "grass never takes part")


func test_surface_has_vertex_colors_reads_the_surface_format() -> void:
	var colored := _make_colored_surface_mesh(_make_orm_material(Color.GREEN))
	assert_true(WindFoliage.surface_has_vertex_colors(colored, 0))
	var plain := _make_two_surface_mesh(
		_make_orm_material(Color.GREEN), _make_orm_material(Color.GREEN)
	)
	assert_false(WindFoliage.surface_has_vertex_colors(plain, 0))
	assert_false(WindFoliage.surface_has_vertex_colors(plain, 1))


func test_apply_material_applies_override_values() -> void:
	var material := _make_orm_material(Color.GREEN)
	var mesh := BoxMesh.new()
	mesh.material = material

	WindFoliage.apply_material(mesh, "grass", {"grass_sway_speed": 3.3})

	var wind_material := mesh.surface_get_material(0) as ShaderMaterial
	assert_eq(wind_material.get_shader_parameter("sway_speed"), 3.3)


func test_apply_material_tags_the_material_with_its_wind_category() -> void:
	var material := _make_orm_material(Color.GREEN)
	var mesh := BoxMesh.new()
	mesh.material = material

	WindFoliage.apply_material(mesh, "tree")

	var wind_material := mesh.surface_get_material(0) as ShaderMaterial
	assert_true(wind_material.has_meta("wind_category"))
	assert_eq(wind_material.get_meta("wind_category"), "tree")


func test_apply_material_skips_a_surface_with_no_basematerial3d() -> void:
	# A source using a raw ShaderMaterial already can't be harvested -- confirm this
	# is a defensive skip, not a crash.
	var original := ShaderMaterial.new()
	var mesh := BoxMesh.new()
	mesh.material = original

	WindFoliage.apply_material(mesh, "grass")

	assert_eq(mesh.surface_get_material(0), original)


func test_apply_material_gives_each_surface_its_own_independently_textured_material() -> void:
	# Regression test for the original design's material_override mistake: a real
	# Geoscatter asset can have separate leaf/stem materials on disjoint faces of one
	# mesh (see docs/scatter-integration.md's "GS Forest seedlings 01"). Each surface
	# must be harvested independently, never all painted with surface 0's textures.
	var leaf_albedo := _make_test_texture(Color.GREEN)
	var leaf_material := ORMMaterial3D.new()
	leaf_material.albedo_texture = leaf_albedo
	var stem_albedo := _make_test_texture(Color.html("#5a3a1a"))
	var stem_material := ORMMaterial3D.new()
	stem_material.albedo_texture = stem_albedo
	var mesh := _make_two_surface_mesh(leaf_material, stem_material)

	WindFoliage.apply_material(mesh, "tree")

	var leaf_wind_material := mesh.surface_get_material(0) as ShaderMaterial
	var stem_wind_material := mesh.surface_get_material(1) as ShaderMaterial
	assert_not_null(leaf_wind_material)
	assert_not_null(stem_wind_material)
	assert_eq(leaf_wind_material.get_shader_parameter("albedo_texture"), leaf_albedo)
	assert_eq(stem_wind_material.get_shader_parameter("albedo_texture"), stem_albedo)
	assert_ne(leaf_wind_material, stem_wind_material)


func test_apply_material_sets_blade_height_from_mesh_aabb_for_grass() -> void:
	var material := _make_orm_material(Color.GREEN)
	var mesh := BoxMesh.new()  # unit cube -- AABB.size.y == 1.0
	mesh.material = material

	WindFoliage.apply_material(mesh, "grass")

	var wind_material := mesh.surface_get_material(0) as ShaderMaterial
	assert_eq(wind_material.get_shader_parameter("blade_height"), mesh.get_aabb().size.y)


func test_apply_material_sets_base_darken_for_grass() -> void:
	var material := _make_orm_material(Color.GREEN)
	var mesh := BoxMesh.new()
	mesh.material = material

	WindFoliage.apply_material(mesh, "grass")

	var wind_material := mesh.surface_get_material(0) as ShaderMaterial
	var base_darken: Variant = wind_material.get_shader_parameter("base_darken")
	assert_not_null(base_darken)
	assert_true(base_darken > 0.0 and base_darken < 1.0)


func test_apply_material_leaves_blade_height_and_base_darken_unset_for_tree() -> void:
	# Trees still cast real shadows and must not be double-darkened by the grass-only
	# base-dark/tip-light gradient -- see apply_material's own docstring. Unset (rather
	# than explicitly 0.0) is confirmed distinguishable here: get_shader_parameter()
	# returns null for a uniform never explicitly set on this ShaderMaterial instance
	# (Godot does not surface the shader's own declared default through that API -- see
	# test_level_environment_manager_wind_materials.gd's _make_tagged_material comment).
	var material := _make_orm_material(Color.GREEN)
	var mesh := BoxMesh.new()
	mesh.material = material

	WindFoliage.apply_material(mesh, "tree")

	var wind_material := mesh.surface_get_material(0) as ShaderMaterial
	assert_null(wind_material.get_shader_parameter("blade_height"))
	assert_null(wind_material.get_shader_parameter("base_darken"))


func test_apply_material_sets_a_finite_zero_blade_height_for_a_flat_grass_mesh() -> void:
	# A flat mesh (AABB.size.y == 0.0, e.g. a degenerate scatter card) must not produce
	# NaN/Inf on the Godot side -- the shader's own guard (blade_height > 0.0 ? ... :
	# 1.0 in wind_foliage_include.gdshaderinc) depends on this uniform actually being
	# the plain value 0.0, not something a division upstream already corrupted.
	var material := _make_orm_material(Color.GREEN)
	var mesh := PlaneMesh.new()
	mesh.material = material
	assert_eq(mesh.get_aabb().size.y, 0.0)

	WindFoliage.apply_material(mesh, "grass")

	var wind_material := mesh.surface_get_material(0) as ShaderMaterial
	var blade_height: float = wind_material.get_shader_parameter("blade_height")
	assert_eq(blade_height, 0.0)
	assert_false(is_nan(blade_height))
	assert_false(is_inf(blade_height))


func test_apply_material_disables_baked_ao_for_every_category() -> void:
	# A per-asset bake (terrain-paint's) that ray-traces a foliage asset against its own
	# intersecting cards writes ~0 into the ORM red channel; Godot multiplies all
	# ambient/sky light by AO, so a map exported that way renders its foliage as a
	# black silhouette. The shader ignores that channel unless told otherwise, and
	# apply_material pins the value explicitly so DebugRenderToggles can restore it.
	for category in ["grass", "tree"]:
		var material := _make_orm_material(Color.GREEN)
		var mesh := BoxMesh.new()
		mesh.material = material

		WindFoliage.apply_material(mesh, category)

		var wind_material := mesh.surface_get_material(0) as ShaderMaterial
		assert_eq(
			wind_material.get_shader_parameter("baked_ao_strength"), WindFoliage.BAKED_AO_STRENGTH
		)
		assert_eq(WindFoliage.BAKED_AO_STRENGTH, 0.0)


func test_presets_carry_a_backlight_value_per_category() -> void:
	for category in ["tree", "grass"]:
		assert_true(WindFoliage.PRESETS[category].has("backlight"))
		var value: float = WindFoliage.PRESETS[category]["backlight"]
		assert_true(value >= 0.0 and value <= 1.0)


func test_apply_material_sets_backlight_from_the_preset() -> void:
	var material := _make_orm_material(Color.GREEN)
	var mesh := BoxMesh.new()
	mesh.material = material

	WindFoliage.apply_material(mesh, "tree")

	var wind_material := mesh.surface_get_material(0) as ShaderMaterial
	assert_eq(
		wind_material.get_shader_parameter("backlight"), WindFoliage.PRESETS["tree"]["backlight"]
	)


func test_presets_carry_flutter_and_gust_values_per_category() -> void:
	for category in ["tree", "grass"]:
		var preset: Dictionary = WindFoliage.PRESETS[category]
		for key in ["flutter_amplitude", "flutter_speed", "gust_strength"]:
			assert_true(preset.has(key), "%s preset lacks %s" % [category, key])
		var gust: float = preset["gust_strength"]
		assert_true(gust >= 0.0 and gust <= 1.0)
		# A flutter above a few centimeters reads as a shimmer at the home zoom.
		var flutter: float = preset["flutter_amplitude"]
		assert_true(flutter > 0.0 and flutter <= 0.03)


func test_apply_material_sets_flutter_and_gust_from_the_preset() -> void:
	var material := _make_orm_material(Color.GREEN)
	var mesh := BoxMesh.new()
	mesh.material = material

	WindFoliage.apply_material(mesh, "grass")

	var wind_material := mesh.surface_get_material(0) as ShaderMaterial
	for key in ["flutter_amplitude", "flutter_speed", "gust_strength"]:
		assert_eq(wind_material.get_shader_parameter(key), WindFoliage.PRESETS["grass"][key])


func test_get_effective_preset_keeps_gust_strength_when_overrides_touch_sway() -> void:
	var preset := WindFoliage.get_effective_preset("tree", {"tree_sway_amplitude": 0.2})
	assert_eq(preset["gust_strength"], WindFoliage.PRESETS["tree"]["gust_strength"])


func test_get_effective_preset_keeps_backlight_when_overrides_touch_sway() -> void:
	var preset := WindFoliage.get_effective_preset("grass", {"grass_sway_speed": 9.0})
	assert_eq(preset["backlight"], WindFoliage.PRESETS["grass"]["backlight"])


func test_process_scatter_instances_leaves_a_rock_multimesh_with_no_wind_override() -> void:
	var scene := Node3D.new()
	var rock := MeshInstance3D.new()
	rock.name = "Rock_0_000"
	var original := _make_orm_material(Color.GRAY)
	var mesh := BoxMesh.new()
	mesh.material = original
	rock.mesh = mesh
	scene.add_child(rock)
	scene.set_meta(
		"tt_gltf_scene_extras",
		{"tt_scatter_instances": {"Rock_0_000": [[0, 0, 0, 0, 0, 0, 1, 1, 1, 1]]}}
	)

	ScatterGlbUtils.process_scatter_instances(scene)

	var multimesh_instance := scene.get_node_or_null("Rock_0_000_MultiMesh") as MultiMeshInstance3D
	assert_not_null(multimesh_instance)
	assert_eq(multimesh_instance.multimesh.mesh.surface_get_material(0), original)

	scene.free()


func test_process_scatter_instances_applies_wind_to_a_grass_multimesh() -> void:
	var scene := Node3D.new()
	var grass := MeshInstance3D.new()
	grass.name = "GrassBlade"
	var mesh := BoxMesh.new()
	mesh.material = _make_orm_material(Color.GREEN)
	grass.mesh = mesh
	scene.add_child(grass)
	scene.set_meta(
		"tt_gltf_scene_extras",
		{"tt_scatter_instances": {"GrassBlade": [[0, 0, 0, 0, 0, 0, 1, 1, 1, 1]]}}
	)

	ScatterGlbUtils.process_scatter_instances(scene)

	var multimesh_instance := scene.get_node_or_null("GrassBlade_MultiMesh") as MultiMeshInstance3D
	assert_not_null(multimesh_instance)
	assert_true(multimesh_instance.multimesh.mesh.surface_get_material(0) is ShaderMaterial)

	scene.free()


func test_process_scatter_instances_bakes_foliage_overrides_into_the_material() -> void:
	var scene := Node3D.new()
	var grass := MeshInstance3D.new()
	grass.name = "GrassBlade"
	var mesh := BoxMesh.new()
	mesh.material = _make_orm_material(Color.GREEN)
	grass.mesh = mesh
	scene.add_child(grass)
	scene.set_meta(
		"tt_gltf_scene_extras",
		{"tt_scatter_instances": {"GrassBlade": [[0, 0, 0, 0, 0, 0, 1, 1, 1, 1]]}}
	)

	ScatterGlbUtils.process_scatter_instances(scene, {"grass_sway_speed": 4.4})

	var multimesh_instance := scene.get_node_or_null("GrassBlade_MultiMesh") as MultiMeshInstance3D
	var material := multimesh_instance.multimesh.mesh.surface_get_material(0) as ShaderMaterial
	assert_eq(material.get_shader_parameter("sway_speed"), 4.4)

	scene.free()


func test_get_shader_no_aa_returns_a_shader_resource() -> void:
	assert_not_null(WindFoliage.get_shader_no_aa())


func test_get_shader_no_aa_is_cached_across_calls() -> void:
	assert_eq(WindFoliage.get_shader_no_aa(), WindFoliage.get_shader_no_aa())


func test_get_shader_no_aa_differs_from_the_antialiased_shader() -> void:
	assert_ne(WindFoliage.get_shader_no_aa(), WindFoliage.get_shader())


func test_every_shipped_wind_variant_pushes_its_shadow_casters() -> void:
	# The foliage-only shadow bias (shadow_caster_offset in wind_foliage_include) keeps a
	# crown's leaf cards from dotting themselves with shadow acne; each variant a map can
	# draw must apply it in vertex() and expose the push as a uniform.
	# The source checked is the variant with its includes (the four real variants share
	# vertex() through wind_foliage_main.gdshaderinc).
	var paths := [
		"res://shaders/wind_foliage.gdshader",
		"res://shaders/wind_foliage_no_aa.gdshader",
		"res://shaders/wind_foliage_painted.gdshader",
		"res://shaders/wind_foliage_painted_no_aa.gdshader",
		"res://shaders/wind_foliage_burn.gdshader",
	]
	for path: String in paths:
		var shader := load(path) as Shader
		var sources := GraphicsWarmup.shader_sources_for([path], FileAccess.get_file_as_string)
		# The pass comes from the engine's IN_SHADOW_PASS, never from the camera's axis: a
		# camera turning past acos(0.999) in one frame must not sink the crowns (camera-3).
		assert_string_contains(
			"\n".join(sources),
			"VERTEX += shadow_caster_offset(MODEL_MATRIX, INV_VIEW_MATRIX, IN_SHADOW_PASS);"
		)
		var names: Array[String] = []
		for uniform: Dictionary in shader.get_shader_uniform_list():
			names.append(String(uniform.name))
		assert_has(names, "shadow_caster_push", path)


func test_collect_wind_foliage_multimeshes_gathers_tree_and_grass() -> void:
	var root := Node3D.new()
	var tree_mm := MultiMeshInstance3D.new()
	tree_mm.set_meta("wind_foliage_category", "tree")
	root.add_child(tree_mm)
	var grass_mm := MultiMeshInstance3D.new()
	grass_mm.set_meta("wind_foliage_category", "grass")
	root.add_child(grass_mm)

	var result: Array[MultiMeshInstance3D] = []
	WindFoliage._collect_wind_foliage_multimeshes(root, result)

	assert_eq(result.size(), 2)
	assert_true(tree_mm in result)
	assert_true(grass_mm in result)

	root.free()


func test_collect_wind_foliage_multimeshes_ignores_untagged_and_invisible() -> void:
	var root := Node3D.new()
	var untagged_mm := MultiMeshInstance3D.new()
	root.add_child(untagged_mm)
	var invisible_tree_mm := MultiMeshInstance3D.new()
	invisible_tree_mm.set_meta("wind_foliage_category", "tree")
	invisible_tree_mm.visible = false
	root.add_child(invisible_tree_mm)

	var result: Array[MultiMeshInstance3D] = []
	WindFoliage._collect_wind_foliage_multimeshes(root, result)

	assert_true(result.is_empty())

	root.free()


func test_collect_wind_foliage_multimeshes_recurses_into_nested_children() -> void:
	var root := Node3D.new()
	var wrapper := Node3D.new()
	root.add_child(wrapper)
	var grass_mm := MultiMeshInstance3D.new()
	grass_mm.set_meta("wind_foliage_category", "grass")
	wrapper.add_child(grass_mm)

	var result: Array[MultiMeshInstance3D] = []
	WindFoliage._collect_wind_foliage_multimeshes(root, result)

	assert_eq(result.size(), 1)

	root.free()


func test_collect_foliage_shader_materials_gathers_from_tree_and_grass() -> void:
	var root := Node3D.new()

	var tree_mm := MultiMeshInstance3D.new()
	tree_mm.set_meta("wind_foliage_category", "tree")
	var tree_multimesh := MultiMesh.new()
	tree_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	tree_multimesh.mesh = BoxMesh.new()
	var tree_mat := ShaderMaterial.new()
	tree_mat.shader = WindFoliage.get_shader()
	tree_multimesh.mesh.surface_set_material(0, tree_mat)
	tree_mm.multimesh = tree_multimesh
	root.add_child(tree_mm)

	var grass_mm := MultiMeshInstance3D.new()
	grass_mm.set_meta("wind_foliage_category", "grass")
	var grass_multimesh := MultiMesh.new()
	grass_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	grass_multimesh.mesh = BoxMesh.new()
	var grass_mat := ShaderMaterial.new()
	grass_mat.shader = WindFoliage.get_shader()
	grass_multimesh.mesh.surface_set_material(0, grass_mat)
	grass_mm.multimesh = grass_multimesh
	root.add_child(grass_mm)

	var result := WindFoliage.collect_foliage_shader_materials(root)

	assert_eq(result.size(), 2)
	assert_true(tree_mat in result)
	assert_true(grass_mat in result)

	root.free()


func test_collect_foliage_shader_materials_returns_empty_for_null_container() -> void:
	var result := WindFoliage.collect_foliage_shader_materials(null)
	assert_true(result.is_empty())


func test_collect_foliage_shader_materials_includes_invisible_multimeshes() -> void:
	# Unlike _collect_wind_foliage_multimeshes (used for the visibility toggle),
	# collect_foliage_shader_materials is also used to swap the Antialiasing shader --
	# a hidden multimesh's material still needs the correct shader for when it becomes
	# visible again (e.g. after the F3 debug panel's foliage-visibility checkbox or the
	# F4 debug toggle hide it, then the player changes the Antialiasing setting).
	var root := Node3D.new()

	var hidden_mm := MultiMeshInstance3D.new()
	hidden_mm.set_meta("wind_foliage_category", "tree")
	hidden_mm.visible = false
	var hidden_multimesh := MultiMesh.new()
	hidden_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	hidden_multimesh.mesh = BoxMesh.new()
	var hidden_mat := ShaderMaterial.new()
	hidden_mat.shader = WindFoliage.get_shader()
	hidden_multimesh.mesh.surface_set_material(0, hidden_mat)
	hidden_mm.multimesh = hidden_multimesh
	root.add_child(hidden_mm)

	var result := WindFoliage.collect_foliage_shader_materials(root)

	assert_eq(result.size(), 1)
	assert_true(hidden_mat in result)

	root.free()
