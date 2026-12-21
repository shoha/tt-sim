extends GutTest

## EyeSky: switches Painted painter_sky.gdshader's eye backdrop on and feeds StreetSkyLook
## skyline params while capping preset fog_sky_affect. Plain Environment resources, no scene.

const SUN := Vector3(0.0, 0.64, 0.77)

var _sky: EyeSky


func before_each() -> void:
	_sky = EyeSky.new()
	_sky.set_map("temperate_forest_summer_s1", 5)


## An Environment as the painted look leaves it (PainterScene: its sky material marked
## with EyeSky.PAINTED_LOOK_SKY_META), with a preset's fog at the default hold on the sky.
func _painted_env() -> Environment:
	var env := Environment.new()
	var material := ShaderMaterial.new()
	material.shader = load("res://painter/shaders/painter_sky.gdshader") as Shader
	material.set_meta(EyeSky.PAINTED_LOOK_SKY_META, true)
	material.set_shader_parameter("foot_color", Color(0.30, 0.56, 0.46))
	var sky := Sky.new()
	sky.sky_material = material
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.fog_enabled = true
	env.fog_sky_affect = 1.0
	return env


func test_the_painted_sky_draws_its_backdrop_at_the_eye_and_not_after() -> void:
	var env := _painted_env()
	var sky := env.sky
	var material := sky.sky_material as ShaderMaterial
	_sky.sync(env, SUN)
	assert_true(_sky.is_active(), "EyeSky activates on Painted sky")
	assert_eq(_sky.material(), material)
	assert_eq(env.sky, sky, "the painted sky stays")
	assert_eq(material.get_shader_parameter("eye_on"), 1.0)
	var params := EyeSky.painter_params("temperate_forest_summer_s1", 5)
	assert_almost_eq(float(material.get_shader_parameter("eye_seed")), params[&"eye_seed"], 1e-5)
	assert_almost_eq(
		float(material.get_shader_parameter("crown_deg")), params[&"crown_deg"], 1e-5, "tree-line"
	)
	assert_eq(env.fog_sky_affect, EyeSky.PAINTER_SKY_FOG, "the fog no longer hides the sky")
	var wanted := SkirtBackdrop.uniforms(env, Vector3(0.0, 0.0, -1.0))
	assert_eq(
		wanted["skirt_hold_m"],
		SkirtBackdrop.EYE_HOLD_M,
		"the ground holds past the edge at the eye"
	)
	_sky.leave()
	assert_false(_sky.is_active())
	assert_eq(material.get_shader_parameter("eye_on"), 0.0, "the table view draws no backdrop")
	assert_eq(env.fog_sky_affect, 1.0, "the fog's hold on the sky is back")
	var orbit := SkirtBackdrop.uniforms(env, Vector3(0.0, 0.0, -1.0))
	assert_eq(orbit["skirt_hold_m"], 0.0, "orbit view has no eye hold")


func test_a_non_painted_environment_is_left_alone() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.4, 0.5, 0.6)
	_sky.sync(env, SUN)
	assert_false(_sky.is_active())
	assert_eq(env.background_mode, Environment.BG_COLOR)
	assert_null(env.sky)
	_sky.leave()


func test_a_biome_change_updates_the_painted_skyline() -> void:
	var env := _painted_env()
	var material := env.sky.sky_material as ShaderMaterial
	_sky.sync(env, SUN)
	var first_seed := float(material.get_shader_parameter("eye_seed"))
	_sky.set_map("boreal_taiga", 0)
	_sky.sync(env, SUN)
	assert_ne(float(material.get_shader_parameter("eye_seed")), first_seed)
	_sky.leave()


func test_two_maps_have_skylines_of_their_own() -> void:
	var a := EyeSky.painter_params("temperate_forest_summer_s1", 5)
	var b := EyeSky.painter_params("temperate_forest_summer_s1", 6)
	var c := EyeSky.painter_params("grassland_meadow_summer_s1", 5)
	assert_ne(a[&"eye_seed"], b[&"eye_seed"], "another seed, another skyline")
	assert_ne(a[&"eye_seed"], c[&"eye_seed"], "another biome, another skyline")
	assert_eq(a.keys().size(), 7)


func test_leaving_painted_sky_switches_the_painted_backdrop_off() -> void:
	var env := _painted_env()
	var material := env.sky.sky_material as ShaderMaterial
	_sky.sync(env, SUN)
	env.background_mode = Environment.BG_COLOR
	env.sky = null
	_sky.sync(env, SUN)
	assert_eq(material.get_shader_parameter("eye_on"), 0.0)
	assert_false(_sky.is_active())
