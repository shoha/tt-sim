extends GutTest

## The light-pool field (utils/light/light_pool_field.gd) and the shaders that read it
## (painter/shaders/light_pool.gdshaderinc): the raster's shape, its partial updates, what it
## publishes, and that every painted light path and TokenToon still compiles with the include.

const ROOM := Rect2(-16.0, -16.0, 32.0, 32.0)
const TORCH := {"position": Vector3(0.0, 1.4, 0.0), "radius": 5.0, "color": Color(1.0, 0.7, 0.35)}
## Every shader whose light() reads the pools, and the files that wrap their bodies.
const SHADERS: Array[String] = [
	"res://painter/shaders/painter_ground.gdshader",
	"res://painter/shaders/painter_ground_dab.gdshader",
	"res://painter/shaders/painter_structure.gdshader",
	"res://painter/shaders/painter_structure_manner.gdshader",
	"res://painter/shaders/painter_prop.gdshader",
	"res://painter/shaders/painter_yard.gdshader",
	"res://painter/shaders/painter_yard_ground.gdshader",
	"res://painter/shaders/painter_plant.gdshader",
	"res://painter/shaders/painter_solid.gdshader",
	"res://painter/shaders/painter_grass_mark.gdshader",
	"res://painter/shaders/painter_tree_blockin.gdshader",
	"res://painter/shaders/painter_tree_blockin_bare.gdshader",
	"res://painter/shaders/painter_tree_blockin_fast.gdshader",
	"res://painter/shaders/painter_tree_stroke.gdshader",
	"res://painter/shaders/painter_tree_stroke_bare.gdshader",
	"res://painter/shaders/painter_water.gdshader",
	"res://shaders/token_toon.gdshader",
]


func _field() -> LightPoolField:
	var field := LightPoolField.new()
	field.set_bounds(ROOM)
	field.set_active(true)
	return field


func _torch(at: Vector2, radius := 5.0, color := Color(1.0, 0.7, 0.35)) -> Dictionary:
	return {"position": Vector3(at.x, 1.4, at.y), "radius": radius, "color": color}


func test_a_light_fills_its_radius_and_falls_off() -> void:
	var field := _field()
	field.set_light("a", TORCH)
	field.flush()
	var near := field.sample(Vector2(0.3, 0.2)).a
	var mid := field.sample(Vector2(2.5, 0.0)).a
	var far := field.sample(Vector2(8.0, 0.0)).a
	assert_gt(near, 0.85, "full near the source")
	assert_between(mid, 0.2, 0.75, "about half way out")
	assert_eq(far, 0.0, "nothing past the radius")
	var c := field.sample(Vector2(0.3, 0.2))
	assert_almost_eq(c.r, 1.0, 0.01, "the colour's largest channel is 1")
	assert_almost_eq(c.b, 0.35, 0.02, "in the light's colour")


func test_a_wall_stops_a_pool() -> void:
	var field := _field()
	var wall := PackedVector2Array(
		[Vector2(1.5, -4.0), Vector2(1.8, -4.0), Vector2(1.8, 4.0), Vector2(1.5, 4.0)]
	)
	field.set_occluders([wall] as Array[PackedVector2Array])
	field.set_light("a", TORCH)
	field.flush()
	assert_gt(field.sample(Vector2(1.0, 0.0)).a, 0.3, "lit before the wall")
	assert_eq(field.sample(Vector2(2.5, 0.0)).a, 0.0, "dark behind it")
	assert_gt(field.sample(Vector2(-2.5, 0.0)).a, 0.3, "lit on the open side")


## Beside a wall's end the cut turns over several bins, not at one: a soft wedge, not a notch.
func test_a_walls_end_casts_a_soft_edge() -> void:
	var depth := PackedFloat32Array()
	depth.resize(LightPoolField.BINS)
	depth.fill(20.0)
	for b in 64:
		depth[b] = 2.0
	var at := func(bin: float) -> float:
		return LightPoolField.cut(depth, bin / LightPoolField.BINS * TAU, 4.0, 0.0)
	assert_almost_eq(at.call(30.5), 1.0, 1e-4, "behind the wall: dark")
	assert_almost_eq(at.call(120.5), 0.0, 1e-4, "clear of it: lit")
	var edge: float = at.call(64.5)
	assert_between(edge, 0.1, 0.9, "at the wall's end the cut is part way")
	assert_gt(at.call(62.5), edge, "and it turns over several bins")
	assert_lt(at.call(66.5), edge)


func test_a_light_inside_an_outline_is_not_stopped_by_it() -> void:
	var field := _field()
	var pillar := PackedVector2Array(
		[Vector2(-0.3, -0.3), Vector2(0.3, -0.3), Vector2(0.3, 0.3), Vector2(-0.3, 0.3)]
	)
	field.set_occluders([pillar] as Array[PackedVector2Array])
	field.set_light("a", TORCH)
	field.flush()
	assert_gt(field.sample(Vector2(2.0, 0.0)).a, 0.3, "a torch set into a wall lights the room")


func test_two_lights_sum() -> void:
	var field := _field()
	field.set_light("a", _torch(Vector2(-2.0, 0.0)))
	field.flush()
	var one := field.sample(Vector2(0.0, 0.0)).a
	field.set_light("b", _torch(Vector2(2.0, 0.0), 5.0, Color(0.7, 0.83, 1.0)))
	field.flush()
	var two := field.sample(Vector2(0.0, 0.0))
	assert_gt(two.a, one + 0.1, "two pools add where they overlap")
	assert_lte(two.a, 1.0)
	assert_gt(two.b, 0.5, "and their colours mix where they meet")


func test_removing_a_light_clears_only_its_area() -> void:
	var field := _field()
	field.set_light("a", _torch(Vector2(-9.0, -9.0), 3.0))
	field.set_light("b", _torch(Vector2(9.0, 9.0), 3.0))
	field.flush()
	var kept := field.sample(Vector2(9.0, 9.0))
	field.remove_light("a")
	field.flush()
	assert_eq(field.sample(Vector2(-9.0, -9.0)).a, 0.0, "its pool is gone")
	assert_eq(field.sample(Vector2(9.0, 9.0)), kept, "the other pool is untouched")
	var reach := 3.0 * LightPoolField.EDGE_REACH * 2.0 / field.texel_m
	assert_lte(int(field.stats()["texels"]), ceili(reach + 2) * ceili(reach + 2), "only its rect")


func test_an_empty_list_publishes_a_zero_field() -> void:
	var field := _field()
	field.flush()
	assert_false(field.published["on"], "no lights: the pools are off")
	field.set_light("a", TORCH)
	field.flush()
	assert_true(field.published["on"], "a light: on")
	field.clear()
	field.flush()
	assert_false(field.published["on"], "removed: off again")
	assert_eq(field.sample(Vector2.ZERO), Color(0, 0, 0, 0), "and the field is zero")


func test_the_pools_are_off_while_the_board_is_not_painted() -> void:
	var field := _field()
	field.set_light("a", TORCH)
	field.flush()
	field.set_active(false)
	assert_false(field.published["on"])


func test_an_owner_replaces_only_its_own_lights() -> void:
	var field := _field()
	field.set_light("doc:1", TORCH)
	var both := {"fire:0": _torch(Vector2(5.0, 5.0)), "fire:1": _torch(Vector2(-5.0, 5.0))}
	field.set_lights("fire:", both)
	field.set_lights("fire:", {"fire:1": _torch(Vector2(-5.0, 5.0))})
	assert_eq(field.count(), 2, "the document's light and one fire light")


func test_every_pool_reading_shader_compiles() -> void:
	for path in SHADERS:
		var shader := load(path) as Shader
		assert_not_null(shader, path)
		if shader != null:
			assert_gt(shader.get_shader_uniform_list().size(), 0, "%s compiles" % path)
	for defines: String in ["#define MODE_SCISSOR\n", "#define MODE_BLEND\n#define CULL_OFF\n"]:
		var variant := Shader.new()
		variant.code = (load("res://shaders/token_toon.gdshader") as Shader).code.replace(
			"shader_type spatial;", "shader_type spatial;\n" + defines
		)
		assert_gt(variant.get_shader_uniform_list().size(), 0, "TokenToon %s" % defines.strip_edges())
