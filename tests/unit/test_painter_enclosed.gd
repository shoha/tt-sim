extends GutTest

## The enclosed base of the painted look (PainterSheet.is_enclosed, PainterScene's fixed key;
## docs/systems/painter.md "Enclosed moods"): an enclosed mood has no sun and no clock, a dim fixed
## key that never leaves the board black, and the five indoor presets route to it.

const PROVISIONAL := "enclosed_provisional"
const INDOOR_PRESETS: Array[String] = [
	"indoor_neutral",
	"dungeon_dark",
	"dungeon_crypt",
	"cave",
	"tavern",
]


func _enclosed(core: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for mood: String in PainterSheet.MOODS:
		if PainterSheet.is_enclosed(core, mood):
			out.append(mood)
	return out


func test_the_provisional_mood_is_enclosed_and_mapped_from_the_indoor_presets() -> void:
	var core := PainterSheet.load_sheet("core")
	assert_eq(_enclosed(core), [PROVISIONAL] as Array[String])
	for preset: String in INDOOR_PRESETS:
		assert_eq(RenderStyle.mood_for_preset(preset), PROVISIONAL, "%s maps to enclosed" % preset)
	for preset: String in RenderStyle.MOOD_FOR_PRESET:
		if not INDOOR_PRESETS.has(preset):
			assert_ne(RenderStyle.mood_for_preset(preset), PROVISIONAL, "%s is open-sky" % preset)


## The key's own rules: it stands between 30 and 70 degrees up, and the ground under it is dim but
## never black (OKLCH lightness 0.15 to 0.45), at every hour.
func test_an_enclosed_key_is_dim_and_never_black() -> void:
	var core := PainterSheet.load_sheet("core")
	for mood in _enclosed(core):
		var el := PainterSheet.number(core, mood, "key-el", 0.0)
		assert_between(el, 30.0, 70.0, mood)
		for hour_el: float in [-20.0, 0.0, 45.0, 80.0]:
			var at := PainterSheet.clock_elevation(core, mood, hour_el)
			assert_eq(at, el, "%s takes its key's elevation at every hour" % mood)
			var ground := PainterSheet.tone_lch(core, mood, "ground", at)
			assert_between(ground.x, 0.15, 0.45, "%s ground" % mood)


## The clock does not move the key: two takes at a night and a noon sun leave the key at one
## rotation and the scene with one set of tones, and publish no sun (weight 0: the fire's gate is
## open).
func test_the_clock_does_not_change_the_key() -> void:
	var scene := PainterScene.new()
	var sun := DirectionalLight3D.new()
	add_child_autofree(sun)
	sun.rotation = Vector3(deg_to_rad(10.0), 0.4, 0.0)
	assert_true(scene.take(null, sun, "core", PROVISIONAL, -15.0))
	var night_rot := sun.rotation
	var night_tones: Dictionary = scene.applied["tones"]
	scene.release()
	sun.rotation = Vector3(deg_to_rad(-70.0), 2.1, 0.0)
	assert_true(scene.take(null, sun, "core", PROVISIONAL, 70.0))
	assert_almost_eq(sun.rotation, night_rot, Vector3.ONE * 1e-5, "one key at every hour")
	assert_eq(scene.applied["tones"], night_tones, "one set of tones")
	assert_eq(scene.key_weight, 0.0, "no sun is published")
	assert_almost_eq(rad_to_deg(-sun.rotation.x), 50.0, 1e-3, "from key-el")
	scene.release()


func test_an_open_sky_mood_still_follows_the_clock() -> void:
	var core := PainterSheet.load_sheet("core")
	assert_eq(PainterSheet.clock_elevation(core, "summer", 12.5), 12.5)
	assert_false(PainterSheet.is_enclosed(core, "summer"))


## None of the five indoor presets leak Classic preset fog onto enclosed_provisional (which would
## veil the room and overwrite the void sky), while outdoor fog presets keep their fog intact and
## PainterScene.release() restores the saved fog properties cleanly.
func test_indoor_presets_clear_classic_fog_and_outdoor_fog_stays_intact() -> void:
	var root := Node3D.new()
	add_child_autofree(root)
	var manager := LevelEnvironmentManager.new()
	for preset: String in INDOOR_PRESETS:
		var level := LevelData.new()
		level.environment_preset = preset
		manager.apply_level_environment(level, root)
		var env := manager.get_world_environment().environment
		assert_false(env.fog_enabled, "%s disables fog" % preset)
		assert_eq(env.fog_density, 0.0, "%s zeroes fog_density" % preset)
		assert_eq(env.fog_height_density, 0.0, "%s zeroes fog_height_density" % preset)
		assert_eq(env.fog_sky_affect, 0.0, "%s zeroes fog_sky_affect" % preset)
		var sky_mat := env.sky.sky_material as ShaderMaterial
		assert_eq(sky_mat.get_shader_parameter(&"void_on"), 1.0, "%s draws void sky" % preset)
	# Switching from a foggy indoor preset (dungeon_crypt) to a foggy outdoor preset (swamp)
	# restores outdoor fog behavior cleanly.
	manager.apply_environment_settings("dungeon_crypt", {})
	assert_false(manager.get_world_environment().environment.fog_enabled)
	manager.apply_environment_settings("swamp", {})
	var swamp_env := manager.get_world_environment().environment
	assert_true(swamp_env.fog_enabled, "outdoor fog preset keeps fog_enabled")
	assert_gt(swamp_env.fog_density, 0.0, "outdoor fog preset keeps fog_density")
	manager.clear()

	# PainterScene.release() restores fog_enabled and fog_height_density for reapply.
	var crypt_env := EnvironmentPresets.create_environment("dungeon_crypt")
	var had_fog := crypt_env.fog_enabled
	var had_height := crypt_env.fog_height_density
	assert_true(had_fog and had_height > 0.0, "dungeon_crypt preset carries height fog")
	var scene := PainterScene.new()
	assert_true(scene.take(crypt_env, null, RenderStyle.DEFAULT_SHEET, PROVISIONAL, 50.0))
	assert_false(crypt_env.fog_enabled)
	assert_eq(crypt_env.fog_height_density, 0.0)
	scene.release()
	assert_eq(crypt_env.fog_enabled, had_fog, "release restores fog_enabled")
	assert_almost_eq(
		crypt_env.fog_height_density, had_height, 1e-6, "release restores fog_height_density"
	)
