extends GutTest

## Unit tests for LevelEnvironmentManager.apply_rendering_toggles() -- the
## global SSAO/SSR/SDFGI settings' write path onto the live WorldEnvironment.
## Under the Painted look, PainterScene forces ssao_enabled off while SSR and SDFGI follow the
## toggles.


func test_writes_ssr_and_sdfgi_and_keeps_ssao_off_under_painted() -> void:
	var manager := LevelEnvironmentManager.new()
	var root := Node3D.new()
	manager.apply_level_environment(LevelData.new(), root)

	manager.apply_rendering_toggles(true, true, true)

	var env := manager.get_world_environment().environment
	assert_false(env.ssao_enabled, "Painted owns SSAO and keeps it off")
	assert_true(env.ssr_enabled)
	assert_true(env.sdfgi_enabled)
	manager.clear()
	root.free()


func test_writes_all_three_properties_when_disabled() -> void:
	var manager := LevelEnvironmentManager.new()
	var root := Node3D.new()
	manager.apply_level_environment(LevelData.new(), root)
	manager.apply_rendering_toggles(true, true, true)

	manager.apply_rendering_toggles(false, false, false)

	var env := manager.get_world_environment().environment
	assert_false(env.ssao_enabled)
	assert_false(env.ssr_enabled)
	assert_false(env.sdfgi_enabled)
	manager.clear()
	root.free()


func test_toggles_are_independent() -> void:
	var manager := LevelEnvironmentManager.new()
	var root := Node3D.new()
	manager.apply_level_environment(LevelData.new(), root)

	manager.apply_rendering_toggles(false, true, false)

	var env := manager.get_world_environment().environment
	assert_false(env.ssao_enabled)
	assert_true(env.ssr_enabled)
	assert_false(env.sdfgi_enabled)
	manager.clear()
	root.free()


func test_is_a_safe_no_op_before_any_world_environment_exists() -> void:
	var manager := LevelEnvironmentManager.new()

	manager.apply_rendering_toggles(true, true, true)  # must not error

	assert_null(manager.get_world_environment())
