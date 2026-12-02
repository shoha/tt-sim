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
	# Cropped above the horizon: the last row is the tile's horizon colour, not the ground's.
	assert_almost_eq(bottom.b, (sky["tile_horizon_color"] as Color).b, 0.01)


## The Sky card critic (ui-play-polish r11): Sunset's tile read as the stormiest grey sky and
## Night's as a missing picture. Sunset's mean colour is warm and coloured, Night's is lit.
func test_sunset_tile_is_warm_and_night_tile_is_lit() -> void:
	var sunset_path: String = EnvironmentPresets.SKY_PRESETS["sunset"]["tile"]
	var sunset := _mean_oklch(Image.load_from_file(ProjectSettings.globalize_path(sunset_path)))
	gut.p("sunset tile mean OKLCH %s" % sunset)
	assert_between(sunset.z, 20.0, 80.0, "Sunset's mean hue is warm")
	assert_gte(sunset.y, 0.05, "Sunset's mean chroma shows its colour")
	var night := _mean_oklch(SwatchTextures.sky_gradient("night_sky").get_image())
	gut.p("night tile mean OKLCH %s" % night)
	assert_gte(night.x, 0.28, "Night is a deep blue, not a near-black slab")
	assert_between(night.z, 250.0, 300.0, "Night keeps its blue hue")


## Mean colour of `image` (sRGB) in OKLab, as OKLCH: (L, chroma, hue in degrees).
func _mean_oklch(image: Image) -> Vector3:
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
	var mean := sum / float(image.get_width() * image.get_height())
	var hue := fposmod(rad_to_deg(atan2(mean.z, mean.y)), 360.0)
	return Vector3(mean.x, Vector2(mean.y, mean.z).length(), hue)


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


func test_water_swatch_paints_deep_over_shallows_and_caches() -> void:
	var swatch := SwatchTextures.water_swatch("lagoon")
	assert_eq(swatch.get_width(), SwatchTextures.WATER_SWATCH_SIZE)
	assert_eq(swatch.get_height(), SwatchTextures.WATER_SWATCH_SIZE)
	var image := swatch.get_image()
	var deep: Color = WaterPresets.PALETTES["lagoon"]["water_color"]
	var shallows: Color = WaterPresets.PALETTES["lagoon"]["shore_color"]
	# RGBA8 pixels are 8-bit, so compare with the hex-quantisation tolerance.
	assert_true(
		WaterSettings.colors_match(image.get_pixel(2, 2), Color(deep.r, deep.g, deep.b, 1.0))
	)
	assert_true(
		WaterSettings.colors_match(
			image.get_pixel(2, SwatchTextures.WATER_SWATCH_SIZE - 3),
			Color(shallows.r, shallows.g, shallows.b, 1.0)
		)
	)
	assert_same(swatch, SwatchTextures.water_swatch("lagoon"), "cached per name")


func test_water_swatch_unknown_palette_is_grey() -> void:
	var image := SwatchTextures.water_swatch("no_such_palette").get_image()
	assert_true(WaterSettings.colors_match(image.get_pixel(0, 0), SwatchTextures.FALLBACK))
