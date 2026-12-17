extends GutTest

## The enclosed base of the painted look (PainterSheet.is_enclosed, PainterScene's fixed key;
## docs/systems/painter.md "Enclosed moods"): an enclosed mood has no sun and no clock, a dim fixed
## key that never leaves the board black, and no preset maps to the provisional one.

const PROVISIONAL := "enclosed_provisional"


func _enclosed(core: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for mood: String in PainterSheet.MOODS:
		if PainterSheet.is_enclosed(core, mood):
			out.append(mood)
	return out


func test_the_provisional_mood_is_enclosed_and_mapped_from_no_preset() -> void:
	var core := PainterSheet.load_sheet("core")
	assert_eq(_enclosed(core), [PROVISIONAL] as Array[String])
	assert_false(RenderStyle.MOOD_FOR_PRESET.values().has(PROVISIONAL), "no preset draws it")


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
