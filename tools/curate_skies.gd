extends SceneTree

## Curates the shipped HDRI skies from tools/skies_manifest.json. For each entry it
## writes assets/skies/<key>.exr (1024x512, Lanczos) with a VRAM-compressed import
## sidecar, <key>_preview.png (280x70, the full horizon band, tone-mapped with a display
## exposure normalised per sky), measures the sun azimuth (brightest column above the
## horizon) and an exposure multiplier that brings the sky band's mean luminance to the
## clear-day gradient's, then writes assets/skies/curation_report.json and prints
## SKY_PRESETS entries and licence rows to paste. Idempotent; only touches assets/skies/.
## Run: godot --headless --editor --path . --script res://tools/curate_skies.gd --quit-after 3
## (--editor is required for Image.save_exr; --quit-after ends the editor process.)
##
## <key>_tile.png is the sky picture on the Sky card's tile, baked from the SHIPPED panorama
## and the shipped SKY_PRESETS energy (so `-- --tiles` re-bakes only the tiles, without the
## manifest's sources): a 2:1 strip of sky from about 45 degrees up down to the horizon, no
## ground, a 100 degree window with the sun's glow near its left edge, exposed as in play
## (one exposure for every sky times its energy, set so Clear's middle tone is a bright day
## blue) and tone-mapped with a soft shoulder. No sky's middle tone passes Clear's: the
## tiles were exposed one by one before (ui-play-polish r7), which made the sun-lit clear
## day the dullest of them.

const MANIFEST_PATH := "res://tools/skies_manifest.json"
const OUT_DIR := "res://assets/skies/"
const REPORT_PATH := "res://assets/skies/curation_report.json"
const PANORAMA_WIDTH := 1024
const PREVIEW_WIDTH := 280
const PREVIEW_HEIGHT := 70
const PREVIEW_TOP := 0.20
const PREVIEW_BOTTOM := 0.60
## The tile's window on the panorama: rows (fractions of its height; 0.5 is the horizon) and
## columns (degrees wide, its centre this far past the sun's azimuth).
## SwatchTextures.SKY_TILE_WIDTH and SKY_TILE_HEIGHT (not referenced: SwatchTextures pulls in
## scripts that need the autoloads, which a --script run does not have).
const TILE_WIDTH := 128
const TILE_HEIGHT := 64
const TILE_SKY_TOP := 0.25
const TILE_SKY_BOTTOM := 0.49
const TILE_SPAN_DEG := 100.0
const TILE_SUN_OFFSET_DEG := 35.0
## Clear's median linear luminance after exposure, before the tone curve: a bright day.
const TILE_CLEAR_LEVEL := 0.9
## No other sky's median passes this share of Clear's.
const TILE_BRIGHTEST_SHARE := 0.92
## The tone curve's white point (extended Reinhard per channel).
const TILE_WHITE := 4.0
## Skies whose panorama carries too little colour for the tile to read as its word go through a
## graduated colour filter, as on a camera lens, before exposure: each row is tinted from the
## preset's sky_top_color at the top to its sky_horizon_color at the horizon (luminance kept),
## mixed in by this strength. Sunset's panorama is near neutral above the horizon at every
## azimuth (OKLCH chroma 0.015 at most, hue about 95; ui-play-polish r11), so no window or
## exposure showed a warm band and its tile read as the stormiest grey sky.
const TILE_GRAD_FILTER := {"sunset": 0.8}
const SUN_BAND := 0.45
const ENERGY_BAND := 0.5
const ENERGY_MIN := 0.05
const ENERGY_MAX := 4.0
const PREVIEW_TARGET_LUMINANCE := 0.35
## Only the params Godot needs to see before its first import; the editor rewrites the
## sidecar with uid, dest paths and every remaining param on import.
const IMPORT_SIDECAR := """[remap]

importer="texture"
type="CompressedTexture2D"

[params]

compress/mode=2
compress/high_quality=false
compress/lossy_quality=0.7
compress/uastc_level=0
compress/rdo_quality_loss=0.0
compress/hdr_compression=1
compress/normal_map=0
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
roughness/mode=0
roughness/src_normal=""
process/channel_remap/red=0
process/channel_remap/green=1
process/channel_remap/blue=2
process/channel_remap/alpha=3
process/fix_alpha_border=true
process/premult_alpha=false
process/normal_map_invert_y=false
process/hdr_as_srgb=false
process/hdr_clamp_exposure=false
process/size_limit=0
detect_3d/compress_to=0
"""


func _init() -> void:
	if OS.get_cmdline_user_args().has("--tiles"):
		quit(0 if _bake_tiles() else 1)
		return
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST_PATH))
	if manifest == null or not manifest is Array:
		push_error("curate_skies: cannot read %s" % MANIFEST_PATH)
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var reference := _gradient_reference_luminance()
	var report := {}
	var skipped := 0
	for entry in manifest:
		var row := _curate(entry, reference)
		if row.is_empty():
			skipped += 1
			continue
		report[entry["key"]] = row
	var report_file := FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if report_file == null:
		push_error("curate_skies: cannot write %s" % REPORT_PATH)
		quit(1)
		return
	report_file.store_string(JSON.stringify(report, "\t"))
	report_file.close()
	_print_entries(manifest, report)
	# The tiles read SKY_PRESETS' energies: paste the printed entries, then run `-- --tiles`.
	_bake_tiles()
	if skipped > 0:
		push_error("curate_skies: %d entr%s skipped" % [skipped, "y" if skipped == 1 else "ies"])
		quit(1)
	else:
		quit()


func _curate(entry: Dictionary, reference: float) -> Dictionary:
	var key: String = entry["key"]
	var source: String = entry["source"]
	var image := Image.load_from_file(source)
	if image == null:
		push_error("curate_skies: cannot load %s" % source)
		return {}
	image.resize(PANORAMA_WIDTH, PANORAMA_WIDTH / 2, Image.INTERPOLATE_LANCZOS)
	var width := image.get_width()
	var height := image.get_height()

	var energy: float
	if entry.get("energy") != null:
		energy = float(entry["energy"])
	else:
		var mean := _mean_luminance(image, 0, int(height * ENERGY_BAND))
		energy = clampf(reference / maxf(mean, 0.000001), ENERGY_MIN, ENERGY_MAX)
	var sun_azimuth := _sun_azimuth(image)

	var panorama_path := OUT_DIR + key + ".exr"
	if image.save_exr(panorama_path, false) != OK:
		push_error("curate_skies: cannot write %s" % panorama_path)
		return {}
	var sidecar_path := panorama_path + ".import"
	if not FileAccess.file_exists(sidecar_path):
		var sidecar := FileAccess.open(sidecar_path, FileAccess.WRITE)
		if sidecar == null:
			push_error("curate_skies: cannot write %s" % sidecar_path)
			return {}
		sidecar.store_string(IMPORT_SIDECAR)
		sidecar.close()

	var display := _display_exposure(image)
	var tile_path := OUT_DIR + key + "_tile.png"
	var preview_path := OUT_DIR + key + "_preview.png"
	if _preview(image, display).save_png(preview_path) != OK:
		push_error("curate_skies: cannot write %s" % preview_path)
		return {}

	print("%s: %dx%d azimuth %.1f energy %.3f" % [key, width, height, sun_azimuth, energy])
	return {
		"panorama": panorama_path,
		"tile": tile_path,
		"preview": preview_path,
		"sun_azimuth_deg": snappedf(sun_azimuth, 0.1),
		"energy": snappedf(energy, 0.001),
		"description": entry["description"],
		"source_name": entry["source_name"],
		"source_site": entry["source_site"],
		"source_url": entry["source_url"],
	}


static func _luminance(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b


static func _mean_luminance(image: Image, row_from: int, row_to: int) -> float:
	var total := 0.0
	var count := 0
	for y in range(row_from, row_to):
		for x in range(image.get_width()):
			total += _luminance(image.get_pixel(x, y))
			count += 1
	return total / maxf(float(count), 1.0)


## Exposure multiplier for tile/preview tone-mapping only, normalised so the sky band's
## mean luminance lands at a fixed, readable target. Independent of the engine energy
## written to the report, so thumbnails stay legible whatever energy is tuned to later.
static func _display_exposure(image: Image) -> float:
	var mean := _mean_luminance(image, 0, int(image.get_height() * ENERGY_BAND))
	return clampf(PREVIEW_TARGET_LUMINANCE / maxf(mean, 0.000001), ENERGY_MIN, ENERGY_MAX)


## Brightest column over the sky band, as degrees of the panorama's own frame.
static func _sun_azimuth(image: Image) -> float:
	var rows := int(image.get_height() * SUN_BAND)
	var best_x := 0
	var best := -1.0
	for x in range(image.get_width()):
		var column := 0.0
		for y in range(rows):
			column += _luminance(image.get_pixel(x, y))
		if column > best:
			best = column
			best_x = x
	return float(best_x) / float(image.get_width()) * 360.0


## Mean luminance of the clear-day gradient's sky half: the exposure every HDRI
## is normalised to so the lighting presets' ambient values keep working. The gradient
## colours are sRGB material colours; convert to linear first so the comparison is in
## the same space as the EXR's linear radiance.
static func _gradient_reference_luminance() -> float:
	var sky: Dictionary = EnvironmentPresets.SKY_PRESETS["clear_day"]
	var top: Color = (sky["sky_top_color"] as Color).srgb_to_linear()
	var horizon: Color = (sky["sky_horizon_color"] as Color).srgb_to_linear()
	return (_luminance(top) + _luminance(horizon)) / 2.0


static func _tone_map(image: Image, energy: float) -> Image:
	var out := Image.create(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8)
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var c := image.get_pixel(x, y) * energy
			c = Color(clampf(c.r, 0.0, 1.0), clampf(c.g, 0.0, 1.0), clampf(c.b, 0.0, 1.0), 1.0)
			out.set_pixel(x, y, c.linear_to_srgb())
	return out


static func _band(
	image: Image, top_fraction: float, bottom_fraction: float, w: int, h: int
) -> Image:
	var height := image.get_height()
	var y0 := int(height * top_fraction)
	var y1 := int(height * bottom_fraction)
	var band := image.get_region(Rect2i(0, y0, image.get_width(), y1 - y0))
	band.resize(w, h, Image.INTERPOLATE_LANCZOS)
	return band


## Bakes every HDRI sky's <key>_tile.png from its shipped panorama (see the header). False when a
## panorama cannot be read or a tile cannot be written.
static func _bake_tiles() -> bool:
	var crops := {}
	for key in EnvironmentPresets.SKY_PRESETS:
		var sky: Dictionary = EnvironmentPresets.SKY_PRESETS[key]
		if not sky.has("panorama") or not sky.has("tile"):
			continue
		var image := Image.load_from_file(ProjectSettings.globalize_path(sky["panorama"]))
		if image == null:
			push_error("curate_skies: cannot load %s" % sky["panorama"])
			return false
		var crop := _sky_crop(image, float(sky.get("sun_azimuth_deg", 0.0)))
		if TILE_GRAD_FILTER.has(key):
			crop = _grad_filter(
				crop, sky["sky_top_color"], sky["sky_horizon_color"], TILE_GRAD_FILTER[key]
			)
		crops[key] = crop
	if not crops.has("clear_day"):
		push_error("curate_skies: the tiles are exposed from clear_day, which has no panorama")
		return false
	var clear_energy := float(EnvironmentPresets.SKY_PRESETS["clear_day"].get("energy", 1.0))
	var scale := TILE_CLEAR_LEVEL / maxf(_median_luminance(crops["clear_day"]) * clear_energy, 1e-6)
	for key in crops:
		var sky: Dictionary = EnvironmentPresets.SKY_PRESETS[key]
		var crop: Image = crops[key]
		var exposure := scale * float(sky.get("energy", 1.0))
		var level := _median_luminance(crop) * exposure
		var cap := TILE_CLEAR_LEVEL * (1.0 if key == "clear_day" else TILE_BRIGHTEST_SHARE)
		if level > cap:
			exposure *= cap / level
		var tile := _tone_map_soft(crop, exposure)
		if tile.save_png(sky["tile"]) != OK:
			push_error("curate_skies: cannot write %s" % sky["tile"])
			return false
		print("tile %s: exposure %.3f median %.3f" % [key, exposure, minf(level, cap)])
	return true


## The tile's window on `image`: TILE_SPAN_DEG wide (wrapping round the seam), centred
## TILE_SUN_OFFSET_DEG past `sun_deg`, rows TILE_SKY_TOP to TILE_SKY_BOTTOM, scaled to the
## tile size. Linear radiance, unclamped.
static func _sky_crop(image: Image, sun_deg: float) -> Image:
	var w := image.get_width()
	var h := image.get_height()
	var span := int(w * TILE_SPAN_DEG / 360.0)
	var x0 := int(fposmod(sun_deg + TILE_SUN_OFFSET_DEG - TILE_SPAN_DEG / 2.0, 360.0) / 360.0 * w)
	var y0 := int(h * TILE_SKY_TOP)
	var rows := int(h * TILE_SKY_BOTTOM) - y0
	var crop := Image.create(span, rows, false, image.get_format())
	var first := mini(span, w - x0)
	crop.blit_rect(image, Rect2i(x0, y0, first, rows), Vector2i.ZERO)
	if first < span:
		crop.blit_rect(image, Rect2i(0, y0, span - first, rows), Vector2i(first, 0))
	crop.resize(TILE_WIDTH, TILE_HEIGHT, Image.INTERPOLATE_CUBIC)
	return crop


## `image` (linear) through a graduated colour filter: each row's tint runs from `top` at the top
## row to `horizon` at the bottom (sRGB colours, weighted toward the horizon), scaled to unit
## luminance so it recolours without darkening, and mixed in by `strength`.
static func _grad_filter(image: Image, top: Color, horizon: Color, strength: float) -> Image:
	var out := image.duplicate() as Image
	var h := image.get_height()
	for y in range(h):
		var tint := top.lerp(horizon, sqrt(float(y) / maxf(h - 1, 1))).srgb_to_linear()
		var gain := Color(1, 1, 1).lerp(tint / maxf(_luminance(tint), 1e-6), strength)
		for x in range(image.get_width()):
			var c := image.get_pixel(x, y)
			out.set_pixel(x, y, Color(c.r * gain.r, c.g * gain.g, c.b * gain.b, c.a))
	return out


static func _median_luminance(image: Image) -> float:
	var values: Array[float] = []
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			values.append(_luminance(image.get_pixel(x, y)))
	values.sort()
	return values[values.size() / 2]


## Extended Reinhard per channel with TILE_WHITE as white: a soft shoulder, so the sun's glow
## rolls off rather than clipping in a hard white blot.
static func _tone_map_soft(image: Image, exposure: float) -> Image:
	var out := Image.create(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8)
	var white2 := TILE_WHITE * TILE_WHITE
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var c := image.get_pixel(x, y) * exposure
			var mapped := Color(0, 0, 0, 1)
			for i in 3:
				var v := maxf(c[i], 0.0)
				mapped[i] = clampf(v * (1.0 + v / white2) / (1.0 + v), 0.0, 1.0)
			out.set_pixel(x, y, mapped.linear_to_srgb())
	return out


static func _preview(image: Image, energy: float) -> Image:
	return _tone_map(
		_band(image, PREVIEW_TOP, PREVIEW_BOTTOM, PREVIEW_WIDTH, PREVIEW_HEIGHT), energy
	)


func _print_entries(manifest: Array, report: Dictionary) -> void:
	print("\n# SKY_PRESETS entries (add the gradient colours yourself):")
	for entry in manifest:
		var row: Dictionary = report.get(entry["key"], {})
		if row.is_empty():
			continue
		print('\t"%s":' % entry["key"])
		print("\t{")
		print('\t\t"description": "%s",' % row["description"])
		print('\t\t"panorama": "%s",' % row["panorama"])
		print('\t\t"tile": "%s",' % row["tile"])
		print('\t\t"preview": "%s",' % row["preview"])
		print('\t\t"sun_azimuth_deg": %.1f,' % row["sun_azimuth_deg"])
		print('\t\t"energy": %.3f,' % row["energy"])
		print("\t},")
	print("\n# Licence rows:")
	for entry in manifest:
		print(
			(
				"| `assets/skies/%s.exr` | %s | %s | %s |"
				% [entry["key"], entry["source_name"], entry["source_site"], entry["source_url"]]
			)
		)
