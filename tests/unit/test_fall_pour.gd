extends GutTest

## The pour of a new waterfall (PainterFallLanding, card fall-pour): its timing, and that a land
## without a new fall makes no landing look.

const TOP := 10.0
const BOT := 8.5
const WATER_SHADER := "res://painter/shaders/painter_water.gdshader"

var _saved_pour_s := 0.0


func before_each() -> void:
	_saved_pour_s = PainterFallLanding.pour_s


func after_each() -> void:
	PainterFallLanding.pour_s = _saved_pour_s


func _record(x: float, z: float) -> PackedFloat32Array:
	return PackedFloat32Array([x, z, 0.0, 1.0, TOP, BOT, 0.0])


func test_the_front_reaches_the_foot_at_pour_s() -> void:
	for s: float in [0.35, 0.45, 0.5]:
		PainterFallLanding.pour_s = s
		var lip := PainterFallLanding.front_y(TOP, BOT, 0.0)
		assert_almost_eq(lip, TOP - PainterFallLanding.LIP_M, 1e-4, "starts at the lip")
		assert_gt(PainterFallLanding.front_y(TOP, BOT, s * 0.9), BOT, "not at the foot before")
		assert_almost_eq(PainterFallLanding.front_y(TOP, BOT, s), BOT, 1e-4, "at the foot at %s" % s)
		assert_false(PainterFallLanding.done(TOP, BOT, s), "the pool still blooms")
		assert_true(PainterFallLanding.done(TOP, BOT, s * 2.0 + 0.5), "over")


func test_the_pour_is_slow_enough_to_read() -> void:
	assert_between(PainterFallLanding.pour_s, 0.35, 0.5)


func test_the_front_falls_and_speeds_up() -> void:
	var s := PainterFallLanding.pour_s
	var a := PainterFallLanding.front_y(TOP, BOT, 0.0)
	var b := PainterFallLanding.front_y(TOP, BOT, s * 0.5)
	var c := PainterFallLanding.front_y(TOP, BOT, s)
	assert_gt(a, b)
	assert_gt(b, c)
	assert_gt(b - c, a - b, "quicker near the foot")


func test_the_pool_blooms_as_the_front_arrives() -> void:
	var s := PainterFallLanding.pour_s
	assert_eq(PainterFallLanding.bloom(s * 0.5), 0.0)
	assert_gt(PainterFallLanding.bloom(s + 0.05), 0.0)
	assert_eq(PainterFallLanding.bloom(s + PainterFallLanding.BLOOM_S), 1.0)


func test_new_fall_finds_only_a_new_record() -> void:
	var one := _record(4.0, 5.0)
	assert_true(PainterFallLanding.new_fall(one, one).is_empty(), "the same fall is not new")
	assert_true(PainterFallLanding.new_fall(PackedFloat32Array(), one).is_empty(), "none")
	var two := one.duplicate()
	two.append_array(_record(20.0, 5.0))
	var fall := PainterFallLanding.new_fall(two, one)
	assert_eq(fall.get("xz"), Vector2(20.0, 5.0))


func test_a_land_without_a_new_fall_makes_no_landing_look() -> void:
	var map := Node3D.new()
	add_child_autofree(map)
	var mat := ShaderMaterial.new()
	mat.shader = load(WATER_SHADER)
	var one := _record(4.0, 5.0)
	PainterFallLanding.landed(map, mat, one, one)
	PainterFallLanding.landed(map, mat, PackedFloat32Array(), PackedFloat32Array())
	assert_eq(map.get_child_count(), 0, "no pour node")
	# An unset uniform reads null (its default, off).
	assert_ne(mat.get_shader_parameter(&"fl_on"), true, "the shader's pour stays off")
	PainterFallLanding.landed(map, mat, one, PackedFloat32Array())
	assert_eq(map.get_child_count(), 1, "a new fall pours")
	assert_eq(mat.get_shader_parameter(&"fl_on"), true)
	map.get_child(0).free()
	assert_eq(mat.get_shader_parameter(&"fl_on"), false, "off once the pour is gone")


func test_a_snapped_pour_reveals_the_ground_with_the_water() -> void:
	# Card river-snapground: the pour drives the ground grid's gr_* uniforms with its own front and
	# bloom, and turns them off when it ends (the settled ground is the derive's).
	var map := Node3D.new()
	add_child_autofree(map)
	var water := ShaderMaterial.new()
	water.shader = load(WATER_SHADER)
	var ground := ShaderMaterial.new()
	ground.shader = load(GroundGrid.CASTER_SHADER)
	var grid: GroundGrid = autofree(GroundGrid.new())
	grid._wet_bound.append(ground)
	var node := PainterFallLanding.new()
	node._fall = PainterFallLanding.new_fall(_record(4.0, 5.0), PackedFloat32Array())
	node._material = water
	node._grid = grid
	map.add_child(node)
	node._begin()
	assert_eq(ground.get_shader_parameter(&"gr_on"), true)
	assert_eq(ground.get_shader_parameter(&"gr_bot"), BOT)
	assert_almost_eq(
		float(ground.get_shader_parameter(&"gr_front")),
		float(water.get_shader_parameter(&"fl_front")),
		1e-6,
		"the ground's front is the water's"
	)
	node.free()
	assert_eq(ground.get_shader_parameter(&"gr_on"), false, "off once the pour is gone")
