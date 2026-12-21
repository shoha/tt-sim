extends GutTest

## Painted swatches: preset swatches and procedural surface swatches are the right size,
## cached per name, and never error for unknown names.


func test_preset_swatch_size_and_cache() -> void:
	var first := SwatchTextures.preset_swatch("dungeon_dark")
	assert_eq(first.get_width(), SwatchTextures.SWATCH_SIZE)
	assert_eq(first.get_height(), SwatchTextures.SWATCH_SIZE)
	assert_same(first, SwatchTextures.preset_swatch("dungeon_dark"))


func test_unknown_preset_produces_texture_without_errors() -> void:
	assert_not_null(SwatchTextures.preset_swatch("no_such_preset"))


func test_rounded_cuts_transparent_corners() -> void:
	var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	var cut := SwatchTextures.rounded(image, 8.0)
	assert_almost_eq(cut.get_pixel(0, 0).a, 0.0, 0.01, "corner pixel cut transparent")
	assert_almost_eq(cut.get_pixel(16, 16).a, 1.0, 0.01, "center stays opaque")


func test_surface_swatch_paints_from_metadata_and_caches() -> void:
	var grass := SwatchTextures.surface_swatch("grass", 32)
	assert_eq(grass.get_width(), 32)
	assert_eq(grass.get_height(), 32)
	assert_same(grass, SwatchTextures.surface_swatch("grass", 32), "cached per surface and size")
	var img := grass.get_image()
	var center := img.get_pixel(16, 16)
	assert_gt(center.g, center.r, "grass swatch reads green from surface.json metadata")
	var tiles := SwatchTextures.surface_swatch("hall_tiles", 32).get_image()
	assert_ne(tiles.get_pixel(2, 2), tiles.get_pixel(10, 2), "chequer floor paints two tones")
	var missing := SwatchTextures.surface_swatch("no_such_surface", 16).get_image()
	assert_true(WaterSettings.colors_match(missing.get_pixel(0, 0), SwatchTextures.FALLBACK))


func test_surface_swatch_ignores_malformed_chequer_tones() -> void:
	var malformed := {
		"role": "built",
		"albedo_mean_linear": [0.25, 0.25, 0.25],
		"paint": {"kind": "chequer", "tones": [[0.1, 0.2], "bad"]},
	}
	var img := SwatchTextures._paint_surface_swatch("bad_chequer", malformed, 16)
	assert_eq(img.get_width(), 16)
	assert_eq(img.get_height(), 16)
