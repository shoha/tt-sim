extends GutTest

## Procedural fallback sky presets: every legacy key builds a ProceduralSkyMaterial with valid
## gradient colors and zero references to deleted assets/skies/ HDRI files.

const KEYS := ["clear_day", "cloudy", "overcast", "morning", "sunset", "dusk", "storm", "night_sky"]
const COLORS := [
	"sky_top_color", "sky_horizon_color", "ground_horizon_color", "ground_bottom_color"
]


func test_every_entry_is_procedural_gradient_only_with_no_hdri_paths() -> void:
	for key in KEYS:
		assert_true(EnvironmentPresets.SKY_PRESETS.has(key), key)
		var entry: Dictionary = EnvironmentPresets.SKY_PRESETS[key]
		assert_false(entry.has("panorama"), "%s has no HDRI panorama path" % key)
		assert_false(entry.has("tile"), "%s has no HDRI tile path" % key)
		assert_false(entry.has("preview"), "%s has no HDRI preview path" % key)
		for color in COLORS:
			assert_true(entry.has(color), "%s keeps %s" % [key, color])
		assert_false(String(entry["description"]).is_empty(), key + " described")


func test_names_include_the_eight_keys() -> void:
	var names := EnvironmentPresets.get_sky_preset_names()
	for key in KEYS:
		assert_has(names, key)


func test_every_sky_preset_builds_a_procedural_sky() -> void:
	for key in KEYS:
		var sky := EnvironmentPresets.create_sky_from_preset(key)
		assert_not_null(sky, key)
		assert_true(sky.sky_material is ProceduralSkyMaterial, "%s uses procedural sky" % key)
	assert_null(EnvironmentPresets.create_sky_from_preset("no_such_sky"))
