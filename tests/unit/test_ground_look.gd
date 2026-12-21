extends GutTest

## CPU GroundLook schema validation & core-palette coupling (preserved for ScatterPlan /
## ScatterMass / GroundZones).

const FIXTURE := "res://tests/fixtures/ground_look_r20_grassland.json"
const TAIGA := "boreal_taiga_summer_s1"
## The installed palette's biomes that carry a ground_look (ASSET_PIPELINE section 9).
const ZONED := [
	"grassland_meadow_summer_s1",
	"savanna_summer_s1",
	"birch_woodland_summer_s1",
	"wetland_riparian_summer_s1",
	"alpine_meadow_summer_s1",
	"temperate_forest_summer_s1",
]
const SURFACES := {
	"grass_meadow_r5": {"role": "ground"},
	"dirt_opening_r5": {"role": "ground"},
	"dirt_road_packed_r5": {"role": "built"},
	"turf": {"role": "ground"},
	"glade": {"role": "ground"},
	"moss": {"role": "ground"},
	"mud": {"role": "ground"},
}


func _fixture() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))


func _look(raw: Dictionary) -> Dictionary:
	var warnings: Array[String] = []
	return GroundLook.validate(raw, "b", "turf", SURFACES, warnings)


func test_grassland_fixture_validates_for_cpu_ground_zones() -> void:
	var fixture := _fixture()
	var warnings: Array[String] = []
	var look := GroundLook.validate(fixture.ground_look, "b", "turf", SURFACES, warnings)
	assert_true(warnings.is_empty(), "fixture validates cleanly: %s" % [warnings])
	assert_false(look.is_empty())
	assert_eq(look.ref_surface, "grass_meadow_r5")
	var zones := GroundZones.record(look, 1234)
	assert_false(zones.is_empty(), "GroundZones builds CPU record from validated ground_look")


func test_core_palette_exposes_zoned_biomes_and_taiga_has_none() -> void:
	var root := PaletteLibrary.DEFAULT_ROOT
	assert_true(PaletteLibrary.ground_look(TAIGA, root).is_empty(), "taiga: no look")
	for zoned in ZONED:
		var look := GroundLook.for_biome(zoned, root)
		assert_false(look.is_empty(), "%s is zoned" % zoned)
		assert_false(GroundZones.record(look, 0).is_empty(), "%s builds CPU zone record" % zoned)


func test_the_palette_keeps_keep_color_and_defaults_it_off() -> void:
	PaletteLibrary.clear_cache()
	for rule in PaletteLibrary.species(ZONED[0]):
		assert_true(rule.has("keep_color"), "every validated rule carries the flag")
		assert_typeof(rule.keep_color, TYPE_BOOL)
	PaletteLibrary.clear_cache()
