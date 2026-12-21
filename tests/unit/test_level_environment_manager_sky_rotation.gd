extends GutTest

## The orthographic table sky keeps zero sky_rotation (no Classic HDRI domes) and always applies
## SKY_ORTHO_FOV_DEG so the sky renders as a clean flat backdrop across loads and edits.


func _loaded(preset: String) -> LevelEnvironmentManager:
	var manager := LevelEnvironmentManager.new()
	var root: Node3D = autofree(Node3D.new())
	var level_data := LevelData.new()
	level_data.environment_preset = preset
	manager.apply_level_environment(level_data, root)
	return manager


func _sun(azimuth: float, mode: String = "on") -> SunSettings:
	var settings := SunSettings.new()
	settings.azimuth_degrees = azimuth
	settings.mode = mode
	return settings


func test_sky_rotation_stays_zero_across_sun_and_preset_changes() -> void:
	var manager := _loaded("outdoor_day")
	var environment: Environment = manager.get_world_environment().environment
	assert_eq(environment.sky_rotation, Vector3.ZERO)
	manager.apply_sun_settings(_sun(123.0))
	assert_eq(environment.sky_rotation, Vector3.ZERO)
	manager.apply_environment_settings("outdoor_sunset", {})
	assert_eq(environment.sky_rotation, Vector3.ZERO)


func test_sky_is_drawn_at_the_orthographic_fov() -> void:
	var manager := _loaded("outdoor_day")
	var environment: Environment = manager.get_world_environment().environment
	assert_eq(environment.sky_custom_fov, LevelEnvironmentManager.SKY_ORTHO_FOV_DEG)
	environment.sky_custom_fov = 0.0
	manager.apply_environment_settings("outdoor_night", {})
	assert_eq(environment.sky_custom_fov, LevelEnvironmentManager.SKY_ORTHO_FOV_DEG)
	assert_gt(LevelEnvironmentManager.SKY_ORTHO_FOV_DEG, 0.0, "0 means the wide default")
