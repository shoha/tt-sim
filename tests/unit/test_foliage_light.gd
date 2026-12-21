extends GutTest

## Tests for FoliageLight (utils/foliage/foliage_light.gd): the foliage_sun global follows the
## level's sun, tree leaf cutouts take LEAF_SHADOW_PUSH, and wind_foliage_burn.gdshader +
## wind_foliage_include.gdshaderinc preserve the rest_view contract.

const INCLUDE_PATH := "res://shaders/wind_foliage_include.gdshaderinc"
const REST_VIEW_WRITERS: Array[String] = [
	"res://shaders/wind_foliage_burn.gdshader",
]


class FakeGameMap:
	extends Node

	func apply_lofi_overrides(_overrides: Dictionary) -> void:
		pass


func _leaf_mesh(extras: Variant) -> ArrayMesh:
	var box := BoxMesh.new()
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var source := StandardMaterial3D.new()
	source.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	if extras != null:
		source.set_meta("extras", extras)
	mesh.surface_set_material(0, source)
	return mesh


func test_tree_leaf_cutouts_take_the_leaf_shadow_push_and_blended_cards_do_not() -> void:
	var leaf := _leaf_mesh(null)
	WindFoliage.apply_material(leaf, "tree")
	var push: Variant = (leaf.surface_get_material(0) as ShaderMaterial).get_shader_parameter(
		"shadow_caster_push"
	)
	assert_eq(push, FoliageLight.LEAF_SHADOW_PUSH)
	var baked := _leaf_mesh(null)
	(baked.surface_get_material(0) as BaseMaterial3D).transparency = (
		BaseMaterial3D.TRANSPARENCY_ALPHA
	)
	WindFoliage.apply_material(baked, "tree")
	assert_null(
		(baked.surface_get_material(0) as ShaderMaterial).get_shader_parameter(
			"shadow_caster_push"
		),
		"a Blender map's blended surfaces keep the shader default"
	)


func test_wind_shaders_lists_painted_plant_and_excludes_burn() -> void:
	for shader in WindFoliage.wind_shaders():
		assert_true(WindFoliage.is_wind_shader(shader))
	assert_false(WindFoliage.is_wind_shader(load("res://shaders/wind_foliage_burn.gdshader")))


## The text of the function in `text` that starts with `signature`, up to its closing brace at
## the start of a line.
func _function_body(text: String, signature: String) -> String:
	var start := text.find(signature)
	assert_gt(start, -1, "%s is in the shader" % signature)
	var end := text.find("\n}", start)
	return text.substr(start, end - start) if start >= 0 and end > start else ""


# The edge-on cut: taken from the swayed position, a card whose facing sits at the band would pop
# in and out with the wind; taken with the perspective ray under the orthographic orbit camera,
# whose origin moves in with the zoom, it would cut whole pine wedges when zoomed in.
func test_the_edge_on_cut_reads_the_rest_pose_and_the_projections_own_ray() -> void:
	var text := FileAccess.get_file_as_string(INCLUDE_PATH)
	var facing := _function_body(text, "float card_facing(")
	assert_string_contains(facing, "dFdx(rest_vertex_view)", "the card's face at rest")
	assert_string_contains(facing, "projection_matrix[3][3] < 0.5", "the eye's ray in perspective")
	assert_string_contains(
		facing, "vec3(0.0, 0.0, 1.0)", "an orthographic camera's ray is its axis"
	)


func test_every_variant_hands_its_rest_position_to_the_cut_and_the_canopy_fade() -> void:
	var pbr := _function_body(
		FileAccess.get_file_as_string(INCLUDE_PATH), "void apply_wind_foliage_pbr("
	)
	assert_string_contains(pbr, "apply_canopy_fade(rest_vertex_view,", "the fade holds still too")
	for path in REST_VIEW_WRITERS:
		var text := FileAccess.get_file_as_string(path)
		var vertex := _function_body(text, "void vertex()")
		assert_string_contains(vertex, "rest_view = (MODELVIEW_MATRIX * vec4(", path)
		assert_string_contains(text, "VERTEX, rest_view, VIEW_MATRIX", path)


func test_sun_value_points_toward_the_sun_and_weighs_its_energy() -> void:
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	light.light_energy = 2.0
	var value := FoliageLight.sun_value(light)
	assert_almost_eq(Vector3(value.x, value.y, value.z), Vector3.UP, Vector3.ONE * 0.001)
	assert_eq(value.w, 1.0, "energy clamps to a full weight")
	light.light_energy = 0.4
	assert_almost_eq(FoliageLight.sun_value(light).w, 0.4, 0.0001)
	light.light_energy = 1.0
	light.rotation_degrees = Vector3(-4.0, 0.0, 0.0)
	assert_lt(FoliageLight.sun_value(light).w, 0.1, "a sun 4 degrees up weighs little")
	light.rotation_degrees = Vector3(-35.0, 0.0, 0.0)
	assert_eq(FoliageLight.sun_value(light).w, 1.0, "35 degrees up weighs fully")
	light.rotation_degrees = Vector3(10.0, 0.0, 0.0)
	assert_eq(FoliageLight.sun_value(light).w, 0.0, "below the horizon weighs nothing")
	light.visible = false
	assert_eq(FoliageLight.sun_value(light).w, 0.0, "a hidden sun weighs nothing")
	assert_eq(FoliageLight.sun_value(null), FoliageLight.NO_SUN)
	light.free()


func test_the_sun_global_follows_the_level_sun_when_it_changes() -> void:
	var manager := LevelEnvironmentManager.new()
	var game_map := FakeGameMap.new()
	manager.setup(game_map)
	var root := Node3D.new()
	var level := LevelData.new()
	level.visual_settings.sun.mode = "on"
	level.visual_settings.sun.azimuth_degrees = 0.0
	level.visual_settings.sun.elevation_degrees = 45.0
	manager.apply_level_environment(level, root)
	var at_load := FoliageLight.last_sun
	assert_eq(at_load, FoliageLight.sun_value(manager.get_sun_light()), "published at map load")
	assert_gt(at_load.y, 0.6, "45 degrees up")

	var dusk := level.visual_settings.sun.duplicate() as SunSettings
	dusk.azimuth_degrees = 90.0
	dusk.elevation_degrees = 10.0
	manager.apply_sun_settings(dusk)
	var later := FoliageLight.last_sun
	assert_ne(later, at_load, "the Sun pane's change reaches the global")
	assert_almost_eq(later.y, sin(deg_to_rad(10.0)), 0.001)

	dusk.mode = "off"
	manager.apply_sun_settings(dusk)
	assert_eq(FoliageLight.last_sun, FoliageLight.NO_SUN, "sun off, no map light: no sun")
	root.free()
	game_map.free()
