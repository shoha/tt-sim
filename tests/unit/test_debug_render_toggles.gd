extends GutTest

## Unit tests for DebugRenderToggles' node-collection helpers and toggle-state
## defaults (scenes/states/playing/debug_render_toggles.gd). Mirrors the
## collection-helper test style of the fade manager tests. UI wiring and real
## shadow-casting rendering behavior are not covered here -- GUT's --headless mode
## cannot verify real rendering output (see AGENTS.md).


func test_collects_a_tree_tagged_multimesh() -> void:
	var root := Node3D.new()
	var tree_mm := MultiMeshInstance3D.new()
	tree_mm.set_meta("wind_foliage_category", "tree")
	root.add_child(tree_mm)

	var result: Array[MultiMeshInstance3D] = []
	DebugRenderToggles._collect_multimeshes_by_category(root, "tree", result)

	assert_eq(result.size(), 1)
	assert_eq(result[0], tree_mm)

	root.free()


func test_ignores_a_grass_tagged_multimesh_when_collecting_trees() -> void:
	var root := Node3D.new()
	var grass_mm := MultiMeshInstance3D.new()
	grass_mm.set_meta("wind_foliage_category", "grass")
	root.add_child(grass_mm)

	var result: Array[MultiMeshInstance3D] = []
	DebugRenderToggles._collect_multimeshes_by_category(root, "tree", result)

	assert_true(result.is_empty())

	root.free()


func test_collects_a_grass_tagged_multimesh() -> void:
	var root := Node3D.new()
	var grass_mm := MultiMeshInstance3D.new()
	grass_mm.set_meta("wind_foliage_category", "grass")
	root.add_child(grass_mm)

	var result: Array[MultiMeshInstance3D] = []
	DebugRenderToggles._collect_multimeshes_by_category(root, "grass", result)

	assert_eq(result.size(), 1)
	assert_eq(result[0], grass_mm)

	root.free()


func test_ignores_an_untagged_multimesh_instance() -> void:
	var root := Node3D.new()
	var untagged_mm := MultiMeshInstance3D.new()
	root.add_child(untagged_mm)

	var result: Array[MultiMeshInstance3D] = []
	DebugRenderToggles._collect_multimeshes_by_category(root, "tree", result)

	assert_true(result.is_empty())

	root.free()


func test_ignores_an_invisible_tree_tagged_multimesh_instance() -> void:
	var root := Node3D.new()
	var tree_mm := MultiMeshInstance3D.new()
	tree_mm.set_meta("wind_foliage_category", "tree")
	tree_mm.visible = false
	root.add_child(tree_mm)

	var result: Array[MultiMeshInstance3D] = []
	DebugRenderToggles._collect_multimeshes_by_category(root, "tree", result)

	assert_true(result.is_empty())

	root.free()


func test_recurses_into_nested_children_for_multimeshes() -> void:
	var root := Node3D.new()
	var wrapper := Node3D.new()
	root.add_child(wrapper)
	var tree_mm := MultiMeshInstance3D.new()
	tree_mm.set_meta("wind_foliage_category", "tree")
	wrapper.add_child(tree_mm)

	var result: Array[MultiMeshInstance3D] = []
	DebugRenderToggles._collect_multimeshes_by_category(root, "tree", result)

	assert_eq(result.size(), 1)

	root.free()


func test_collect_mesh_instances_finds_a_visible_mesh_with_geometry() -> void:
	var root := Node3D.new()
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.mesh = BoxMesh.new()
	root.add_child(mesh_inst)

	var result: Array[MeshInstance3D] = []
	DebugRenderToggles._collect_mesh_instances(root, result)

	assert_eq(result.size(), 1)
	assert_eq(result[0], mesh_inst)

	root.free()


func test_collect_mesh_instances_skips_a_mesh_instance_with_no_mesh_resource() -> void:
	var root := Node3D.new()
	var mesh_inst := MeshInstance3D.new()
	root.add_child(mesh_inst)

	var result: Array[MeshInstance3D] = []
	DebugRenderToggles._collect_mesh_instances(root, result)

	assert_true(result.is_empty())

	root.free()


func test_collect_mesh_instances_ignores_invisible_mesh_instance() -> void:
	var root := Node3D.new()
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.mesh = BoxMesh.new()
	mesh_inst.visible = false
	root.add_child(mesh_inst)

	var result: Array[MeshInstance3D] = []
	DebugRenderToggles._collect_mesh_instances(root, result)

	assert_true(result.is_empty())

	root.free()


func test_get_toggle_states_defaults_to_everything_on_except_grass_shadows() -> void:
	var toggles := DebugRenderToggles.new()
	add_child_autofree(toggles)

	var states := toggles.get_toggle_states()

	assert_true(states["toggle_foliage_visible"])
	assert_true(states["toggle_tree_shadows"])
	assert_true(states["toggle_map_shadows"])


func test_get_toggle_states_defaults_grass_shadows_to_off() -> void:
	# Grass casts no real shadows by default (a measured performance choice) -- see
	# DebugRenderToggles' _DEFAULT_OFF_CHECKBOX_KEYS docstring.
	var toggles := DebugRenderToggles.new()
	add_child_autofree(toggles)

	var states := toggles.get_toggle_states()

	assert_false(states["toggle_grass_shadows"])


func test_get_toggle_states_defaults_sun_shadows_to_on() -> void:
	var toggles := DebugRenderToggles.new()
	add_child_autofree(toggles)

	var states := toggles.get_toggle_states()

	assert_true(states["toggle_sun_shadows"])


func test_get_toggle_states_defaults_hard_sun_shadows_to_off() -> void:
	var toggles := DebugRenderToggles.new()
	add_child_autofree(toggles)

	var states := toggles.get_toggle_states()

	assert_false(states["toggle_hard_sun_shadows"])


func test_hard_sun_shadows_toggle_round_trip_updates_state() -> void:
	# No RenderingServer getter exists to read back the applied shadow quality (only
	# the setter, directional_soft_shadow_filter_set_quality) -- this covers the
	# toggle's own state tracking; the setter call itself is exercised, not asserted
	# on directly. Ends on toggled(false) so the global renderer setting is left at
	# _get_configured_shadow_quality(), not SHADOW_QUALITY_HARD, for whatever test runs
	# next.
	var toggles := DebugRenderToggles.new()
	add_child_autofree(toggles)

	toggles._on_hard_sun_shadows_toggled(true)
	assert_true(toggles.get_toggle_states()["toggle_hard_sun_shadows"])

	toggles._on_hard_sun_shadows_toggled(false)
	assert_false(toggles.get_toggle_states()["toggle_hard_sun_shadows"])


func test_finds_a_directional_light_child() -> void:
	var root := Node3D.new()
	var sun := DirectionalLight3D.new()
	root.add_child(sun)

	var found := DebugRenderToggles._find_directional_light(root)

	assert_eq(found, sun)

	root.free()


func test_finds_a_directional_light_in_nested_children() -> void:
	var root := Node3D.new()
	var wrapper := Node3D.new()
	root.add_child(wrapper)
	var sun := DirectionalLight3D.new()
	wrapper.add_child(sun)

	var found := DebugRenderToggles._find_directional_light(root)

	assert_eq(found, sun)

	root.free()


func test_find_directional_light_returns_null_when_none_present() -> void:
	var root := Node3D.new()

	var found := DebugRenderToggles._find_directional_light(root)

	assert_null(found)

	root.free()


func test_sun_shadows_toggled_off_disables_shadow_on_the_sun_light() -> void:
	var toggles := DebugRenderToggles.new()
	add_child_autofree(toggles)
	var sun := DirectionalLight3D.new()
	toggles._sun_light = sun

	toggles._on_sun_shadows_toggled(false)

	assert_false(sun.shadow_enabled)

	sun.free()


func test_sun_shadows_toggled_on_re_enables_shadow_on_the_sun_light() -> void:
	var toggles := DebugRenderToggles.new()
	add_child_autofree(toggles)
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = false
	toggles._sun_light = sun

	toggles._on_sun_shadows_toggled(true)

	assert_true(sun.shadow_enabled)

	sun.free()


func test_apply_shadow_setting_true_sets_cast_shadow_on() -> void:
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	DebugRenderToggles._apply_shadow_setting([mesh_inst], true)

	assert_eq(mesh_inst.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)

	mesh_inst.free()


func test_apply_shadow_setting_false_sets_cast_shadow_off() -> void:
	var mesh_inst := MeshInstance3D.new()

	DebugRenderToggles._apply_shadow_setting([mesh_inst], false)

	assert_eq(mesh_inst.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	mesh_inst.free()


func _make_wind_foliage_multimesh(category: String) -> MultiMeshInstance3D:
	var mm_inst := MultiMeshInstance3D.new()
	mm_inst.set_meta("wind_foliage_category", category)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = BoxMesh.new()
	var mat := ShaderMaterial.new()
	mat.shader = WindFoliage.get_shader()
	multimesh.mesh.surface_set_material(0, mat)
	mm_inst.multimesh = multimesh
	return mm_inst


func test_get_toggle_states_defaults_baked_foliage_ao_to_off() -> void:
	var toggles := DebugRenderToggles.new()
	add_child_autofree(toggles)
	assert_false(toggles.get_toggle_states()["toggle_baked_foliage_ao"])


func test_baked_foliage_ao_toggled_on_sets_full_strength_on_every_foliage_material() -> void:
	var root := Node3D.new()
	var grass_mm := _make_wind_foliage_multimesh("grass")
	var tree_mm := _make_wind_foliage_multimesh("tree")
	root.add_child(grass_mm)
	root.add_child(tree_mm)
	var toggles := DebugRenderToggles.new()
	add_child_autofree(toggles)
	toggles._map_container = root
	toggles._collect_nodes()

	toggles._on_baked_foliage_ao_toggled(true)

	for mm in [grass_mm, tree_mm]:
		var mat := mm.multimesh.mesh.surface_get_material(0) as ShaderMaterial
		assert_eq(
			mat.get_shader_parameter("baked_ao_strength"),
			DebugRenderToggles.DEBUG_BAKED_AO_STRENGTH
		)
	assert_true(toggles.get_toggle_states()["toggle_baked_foliage_ao"])
	root.free()


func test_baked_foliage_ao_toggled_off_restores_the_shipped_strength() -> void:
	var root := Node3D.new()
	var grass_mm := _make_wind_foliage_multimesh("grass")
	root.add_child(grass_mm)
	var toggles := DebugRenderToggles.new()
	add_child_autofree(toggles)
	toggles._map_container = root
	toggles._collect_nodes()

	toggles._on_baked_foliage_ao_toggled(true)
	toggles._on_baked_foliage_ao_toggled(false)

	var mat := grass_mm.multimesh.mesh.surface_get_material(0) as ShaderMaterial
	assert_eq(mat.get_shader_parameter("baked_ao_strength"), WindFoliage.BAKED_AO_STRENGTH)
	assert_false(toggles.get_toggle_states()["toggle_baked_foliage_ao"])
	root.free()


func test_toggle_by_index_six_flips_the_seventh_panel_checkbox() -> void:
	# PANEL_ORDER_KEYS has seven entries (index 0..6); index 6 ("baked_foliage_ao") is
	# the seventh checkbox.
	var toggles := DebugRenderToggles.new()
	add_child_autofree(toggles)
	var baked_ao_checkbox := CheckBox.new()
	toggles._checkboxes = {"baked_foliage_ao": baked_ao_checkbox}

	toggles.toggle_by_index(6)

	assert_true(baked_ao_checkbox.button_pressed)

	baked_ao_checkbox.free()


func test_the_panel_holds_only_the_seven_diagnostics_each_with_a_tooltip() -> void:
	assert_eq(DebugRenderToggles.PANEL_ORDER_KEYS.size(), 7)
	assert_eq(DebugRenderToggles.TIPS.size(), DebugRenderToggles.PANEL_ORDER_KEYS.size())
	var toggles := DebugRenderToggles.new()
	add_child_autofree(toggles)
	var states := toggles.get_toggle_states()
	assert_eq(states.size(), 7)
	for key in DebugRenderToggles.PANEL_ORDER_KEYS:
		assert_true(states.has("toggle_" + key), "CSV column for %s" % key)
