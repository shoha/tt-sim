extends GutTest

## The board has one fog, Sky's: the Environment fog its Fog row sets. WeatherRenderer draws
## none, so a level saved with a weather fog_intensity (Weather's old Fog tile) renders with
## Sky's fog value only (critic r3 P2, two fogs; ui-play-polish round 5).


func _level_with_weather_fog(fog: float) -> LevelData:
	var level := LevelData.new()
	level.weather = WeatherSettings.from_dict({"fog_intensity": fog, "rain_intensity": 0.0})
	return level


func _renderer_for(manager: LevelEnvironmentManager) -> WeatherRenderer:
	var renderer := WeatherRenderer.new()
	add_child_autofree(renderer)
	renderer._environment_manager = manager
	return renderer


func test_saved_weather_fog_leaves_sky_fog_off() -> void:
	var level := _level_with_weather_fog(0.8)
	var manager := LevelEnvironmentManager.new()
	manager.apply_level_environment(level, autofree(Node3D.new()))
	var env := manager.get_world_environment().environment
	env.fog_enabled = false
	env.fog_density = 0.01

	_renderer_for(manager).apply_weather(level.weather.to_dict())
	_renderer_for(manager).apply_weather({"fog_intensity": 0.8})

	assert_false(env.fog_enabled, "weather fog does not switch Sky's fog on")
	assert_almost_eq(env.fog_density, 0.01, 0.000001)


func test_saved_weather_fog_keeps_sky_fog_density() -> void:
	var level := _level_with_weather_fog(1.0)
	var manager := LevelEnvironmentManager.new()
	manager.apply_level_environment(level, autofree(Node3D.new()))
	var env := manager.get_world_environment().environment
	env.fog_enabled = true
	env.fog_density = 0.02
	var renderer := _renderer_for(manager)

	renderer.apply_weather(level.weather.to_dict())
	# The old fog tweened the density up over the transition; any part of it would show here.
	await wait_seconds(0.3)
	renderer.clear()

	assert_true(env.fog_enabled, "Sky's fog stays on")
	assert_almost_eq(env.fog_density, 0.02, 0.000001, "Sky's density only, nothing added")
