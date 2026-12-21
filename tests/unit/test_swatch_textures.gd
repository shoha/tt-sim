extends GutTest

## Painted swatches: sky gradients and preset swatches are the right size,
## cached per name, and never error for unknown names.


func test_sky_gradient_size_and_cache() -> void:
	var first := SwatchTextures.sky_gradient("clear_day")
	assert_eq(first.get_width(), SwatchTextures.SKY_TILE_WIDTH)
	assert_eq(first.get_height(), SwatchTextures.SKY_TILE_HEIGHT)
	assert_same(first, SwatchTextures.sky_gradient("clear_day"), "cached per name")


func test_painted_sky_tile_is_sky_only_top_to_horizon() -> void:
	var image := SwatchTextures.sky_gradient("night_sky").get_image()
	assert_eq(image.get_width(), SwatchTextures.SKY_TILE_WIDTH)
	assert_eq(image.get_height(), SwatchTextures.SKY_TILE_HEIGHT)
	var sky: Dictionary = EnvironmentPresets.SKY_PRESETS["night_sky"]
	var top := image.get_pixel(0, 0)
	var bottom := image.get_pixel(0, SwatchTextures.SKY_TILE_HEIGHT - 1)
	assert_ne(top, bottom)
	# Cropped above the horizon: the last row is the tile's horizon color, not the ground's.
	assert_almost_eq(bottom.b, (sky["tile_horizon_color"] as Color).b, 0.01)


## The Sky card: a Sunset tile that reads as the stormiest gray sky, or a Night tile that reads as
## a missing picture, fails. Sunset's mean color is warm and colored, Night's is lit.
func test_sunset_tile_is_warm_and_night_tile_is_lit() -> void:
	var sunset_path: String = EnvironmentPresets.SKY_PRESETS["sunset"]["tile"]
	var sunset := _mean_oklch(Image.load_from_file(ProjectSettings.globalize_path(sunset_path)))
	gut.p("sunset tile mean OKLCH %s" % sunset)
	assert_between(sunset.z, 20.0, 80.0, "Sunset's mean hue is warm")
	assert_gte(sunset.y, 0.05, "Sunset's mean chroma shows its color")
	var night := _mean_oklch(SwatchTextures.sky_gradient("night_sky").get_image())
	gut.p("night tile mean OKLCH %s" % night)
	assert_gte(night.x, 0.28, "Night is a deep blue, not a near-black slab")
	assert_between(night.z, 250.0, 300.0, "Night keeps its blue hue")


## Mean color of `image` (sRGB) in OKLab, as OKLCH: (L, chroma, hue in degrees).
func _mean_oklch(image: Image) -> Vector3:
	return _lch(_mean_oklab(image))


## OKLab (L, a, b) as OKLCH: (L, chroma, hue in degrees).
func _lch(lab: Vector3) -> Vector3:
	var hue := fposmod(rad_to_deg(atan2(lab.z, lab.y)), 360.0)
	return Vector3(lab.x, Vector2(lab.y, lab.z).length(), hue)


## Mean color of `image` (sRGB) in OKLab: (L, a, b).
func _mean_oklab(image: Image) -> Vector3:
	image.convert(Image.FORMAT_RGBA8)
	var sum := Vector3.ZERO
	for y in image.get_height():
		for x in image.get_width():
			var c := image.get_pixel(x, y).srgb_to_linear()
			var l := pow(0.4122214708 * c.r + 0.5363325363 * c.g + 0.0514459929 * c.b, 1.0 / 3.0)
			var m := pow(0.2119034982 * c.r + 0.6806995451 * c.g + 0.1073969566 * c.b, 1.0 / 3.0)
			var s := pow(0.0883024619 * c.r + 0.2817188376 * c.g + 0.6299787005 * c.b, 1.0 / 3.0)
			sum += Vector3(
				0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
				1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
				0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
			)
	return sum / float(image.get_width() * image.get_height())


func test_hdri_keys_use_the_shipped_tile_and_preview() -> void:
	var tile := SwatchTextures.sky_gradient("clear_day")
	assert_eq(tile.get_width(), SwatchTextures.SKY_TILE_WIDTH)
	assert_eq(tile.get_height(), SwatchTextures.SKY_TILE_HEIGHT)
	assert_false(tile is ImageTexture, "shipped PNG, not painted")
	assert_same(tile, SwatchTextures.sky_gradient("clear_day"))
	var preview := SwatchTextures.sky_preview("clear_day")
	assert_eq(preview.get_width(), SwatchTextures.PREVIEW_WIDTH)
	assert_eq(preview.get_height(), SwatchTextures.PREVIEW_HEIGHT)
	assert_false(preview is ImageTexture)
	assert_same(preview, SwatchTextures.sky_preview("clear_day"))


func test_gradient_keys_paint_a_preview_strip() -> void:
	var preview := SwatchTextures.sky_preview("night_sky")
	assert_eq(preview.get_width(), SwatchTextures.PREVIEW_WIDTH)
	assert_eq(preview.get_height(), SwatchTextures.PREVIEW_HEIGHT)
	assert_true(preview is ImageTexture)
	var image := preview.get_image()
	assert_ne(image.get_pixel(0, 0), image.get_pixel(0, SwatchTextures.PREVIEW_HEIGHT - 1))
	assert_not_null(SwatchTextures.sky_preview("no_such_sky"))


func test_preset_swatch_size_and_cache() -> void:
	var first := SwatchTextures.preset_swatch("dungeon_dark")
	assert_eq(first.get_width(), SwatchTextures.SWATCH_SIZE)
	assert_same(first, SwatchTextures.preset_swatch("dungeon_dark"))


func test_unknown_names_produce_textures_without_errors() -> void:
	assert_not_null(SwatchTextures.sky_gradient("no_such_sky"))
	assert_not_null(SwatchTextures.preset_swatch("no_such_preset"))


func test_water_swatch_shades_lit_shallows_to_deeper_and_caches() -> void:
	var swatch := SwatchTextures.water_swatch("lagoon")
	assert_eq(swatch.get_width(), SwatchTextures.WATER_SWATCH_SIZE)
	assert_eq(swatch.get_height(), SwatchTextures.WATER_SWATCH_SIZE)
	var image := swatch.get_image()
	var ends := SwatchTextures.water_tile_colors("lagoon")
	# RGBA8 pixels are 8-bit, so compare with the hex-quantization tolerance.
	assert_true(WaterSettings.colors_match(image.get_pixel(2, 0), ends[0]), "lit shallows on top")
	assert_true(
		WaterSettings.colors_match(
			image.get_pixel(2, SwatchTextures.WATER_SWATCH_SIZE - 1), ends[1]
		),
		"a little deeper at the foot"
	)
	assert_same(swatch, SwatchTextures.water_swatch("lagoon"), "cached per name")


## The Water card: Color tiles that read near-black fail. Every tile is lit (mean OKLab L of 0.35
## or more) and no two are alike (OKLab deltaE of 0.04 or more).
func test_water_tiles_are_lit_and_distinct() -> void:
	var means := {}
	for palette_name in WaterPresets.get_palette_names():
		var lab := _mean_oklab(SwatchTextures.water_swatch(palette_name).get_image())
		gut.p("%s tile mean OKLCH %s" % [palette_name, _lch(lab)])
		assert_gte(lab.x, 0.35, "%s's tile is lit" % palette_name)
		means[palette_name] = lab
	var names: Array = means.keys()
	for i in names.size():
		for j in range(i + 1, names.size()):
			var delta: float = (means[names[i]] as Vector3).distance_to(means[names[j]])
			assert_gte(
				delta, 0.04, "%s and %s tiles differ (deltaE %.3f)" % [names[i], names[j], delta]
			)


func test_water_swatch_unknown_palette_is_gray() -> void:
	var image := SwatchTextures.water_swatch("no_such_palette").get_image()
	assert_true(WaterSettings.colors_match(image.get_pixel(0, 0), SwatchTextures.FALLBACK))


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
