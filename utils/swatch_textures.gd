class_name SwatchTextures
extends RefCounted

## Small textures that show what a choice does: a lighting preset's background
## color over its ambient color, procedural painterly surface swatches driven by
## surface.json metadata, and cropped palette thumbnails. Loaded or painted once
## per name and cached for the process; unknown names paint a neutral gray.

const SWATCH_SIZE := 16
const SWATCH_RADIUS := 4.0
const FALLBACK := Color(0.3, 0.3, 0.3)

static var _cache: Dictionary = {}


## A Look preset's 16 px swatch (its background over its ambient color) for the Look dropdown,
## corners rounded to `radius` (SWATCH_RADIUS: soft, nested in the field's corners; 0: square).
static func preset_swatch(preset_name: String, radius: float = SWATCH_RADIUS) -> ImageTexture:
	var key := "preset:%s:%s" % [preset_name, radius]
	if _cache.has(key):
		return _cache[key]
	var lookup := preset_name if EnvironmentPresets.PRESETS.has(preset_name) else ""
	var config := EnvironmentPresets.get_environment_config(lookup, {}, {})
	var background: Color = config.get("background_color", FALLBACK)
	var ambient: Color = config.get("ambient_light_color", FALLBACK)
	var image := Image.create(SWATCH_SIZE, SWATCH_SIZE, false, Image.FORMAT_RGBA8)
	var split := SWATCH_SIZE / 2
	for y in range(SWATCH_SIZE):
		var color := background if y < split else ambient
		for x in range(SWATCH_SIZE):
			image.set_pixel(x, y, color)
	if radius > 0.0:
		image = rounded(image, radius)
	var texture := ImageTexture.create_from_image(image)
	_cache[key] = texture
	return texture


## A copy of `image` in RGBA8 whose four corners are cut to a quarter circle of `radius` pixels,
## anti-aliased over a pixel. Pure.
static func rounded(image: Image, radius: float) -> Image:
	var out := image.duplicate() as Image
	if out.is_compressed():
		out.decompress()
	out.convert(Image.FORMAT_RGBA8)
	var w := out.get_width()
	var h := out.get_height()
	var r := minf(radius, minf(w, h) * 0.5)
	var reach := ceili(r)
	for y in range(h):
		var cy: float = r if y < reach else (h - r if y >= h - reach else -1.0)
		if cy < 0.0:
			continue
		for x in range(w):
			var cx: float = r if x < reach else (w - r if x >= w - reach else -1.0)
			if cx < 0.0:
				continue
			var cover := clampf(r - Vector2(x + 0.5 - cx, y + 0.5 - cy).length() + 0.5, 0.0, 1.0)
			var color := out.get_pixel(x, y)
			color.a *= cover
			out.set_pixel(x, y, color)
	return out


## A `size` x `size` painted procedural swatch for palette surface `surface_name` under `root`,
## driven by `surface.json`'s `paint` / `albedo_mean_linear`, `role`, and `kind` (zero `.webp`
## texture decode). Cached per (root, surface_name, size).
static func surface_swatch(
	surface_name: String, size: int, root: String = PaletteLibrary.DEFAULT_ROOT
) -> ImageTexture:
	var key := "surface:%s:%s:%d" % [root, surface_name, size]
	if _cache.has(key):
		return _cache[key]
	var surface: Dictionary = PaletteLibrary.surfaces(root).get(surface_name, {})
	var texture := ImageTexture.create_from_image(
		_paint_surface_swatch(surface_name, surface, size)
	)
	_cache[key] = texture
	return texture


## The representative sRGB color of a palette surface entry (`paint.tones` average when stated,
## else `albedo_mean_linear` converted linear->sRGB, else `FALLBACK`). Pure.
static func surface_color(surface: Dictionary, fallback: Color = FALLBACK) -> Color:
	var paint: Variant = surface.get("paint")
	if paint is Dictionary:
		var tones: Variant = (paint as Dictionary).get("tones")
		if tones is Array and not (tones as Array).is_empty():
			var sum := Vector3.ZERO
			var n := 0
			for tone: Variant in tones as Array:
				if tone is Array and (tone as Array).size() == 3:
					sum += Vector3(float(tone[0]), float(tone[1]), float(tone[2]))
					n += 1
			if n > 0:
				var avg := sum / float(n)
				return Color(avg.x, avg.y, avg.z).linear_to_srgb()
	var mean: Variant = surface.get("albedo_mean_linear")
	if mean is Array and (mean as Array).size() == 3:
		return Color(float(mean[0]), float(mean[1]), float(mean[2])).linear_to_srgb()
	return fallback


## Paints a `size` x `size` procedural painterly swatch for `surface_name` from its surface.json
## metadata (`paint`, `albedo_mean_linear`, `role`, `kind`). Pure.
static func _paint_surface_swatch(surface_name: String, surface: Dictionary, size: int) -> Image:
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var base := surface_color(surface, FALLBACK)
	if surface.is_empty():
		image.fill(base)
		return image
	var paint: Dictionary = surface.get("paint", {}) if surface.get("paint") is Dictionary else {}
	var paint_kind := String(paint.get("kind", ""))
	var tones: Array = paint.get("tones", []) if paint.get("tones") is Array else []
	var role := String(surface.get("role", "ground"))
	var seed_v := float(absi(hash(surface_name)) % 997) * 0.13
	var inv := 1.0 / float(maxi(size, 1))
	if (
		paint_kind == "chequer"
		and tones.size() >= 2
		and tones[0] is Array
		and (tones[0] as Array).size() == 3
		and tones[1] is Array
		and (tones[1] as Array).size() == 3
	):
		var t0: Array = tones[0]
		var t1: Array = tones[1]
		var c0 := Color(float(t0[0]), float(t0[1]), float(t0[2])).linear_to_srgb()
		var c1 := Color(float(t1[0]), float(t1[1]), float(t1[2])).linear_to_srgb()
		for y in size:
			for x in size:
				var cell := int(floorf((x + 0.5) * inv * 4.0)) + int(floorf((y + 0.5) * inv * 4.0))
				image.set_pixel(x, y, c0 if (cell & 1) == 0 else c1)
		return image
	var style := _swatch_pattern(surface_name, role, paint_kind)
	var shade := base.darkened(0.24)
	var lit := base.lightened(0.14)
	for y in size:
		var v := (float(y) + 0.5) * inv
		for x in size:
			var u := (float(x) + 0.5) * inv
			var c := _swatch_pixel(u, v, base, lit, shade, style, seed_v)
			c.a = 1.0
			image.set_pixel(x, y, c)
	return image


static func _swatch_pattern(surface_name: String, role: String, paint_kind: String) -> StringName:
	if paint_kind == "boards" or "plank" in surface_name or "board" in surface_name:
		return &"boards"
	if (
		paint_kind in ["ashlar", "slab", "flagstone", "cobble"]
		or "flagstone" in surface_name
		or "cobble" in surface_name
		or "tile" in surface_name
		or "slab" in surface_name
		or "paving" in surface_name
		or "ashlar" in surface_name
	):
		return &"masonry"
	if role == "cliff" or "gravel" in surface_name:
		return &"rock"
	return &"ground"


static func _swatch_pixel(
	u: float, v: float, base: Color, lit: Color, shade: Color, style: StringName, seed_v: float
) -> Color:
	var wave := (
		0.5
		+ 0.3 * sin(u * 13.0 + v * 7.0 + seed_v) * cos(v * 11.0 - u * 5.0 + seed_v * 0.7)
		+ 0.2 * sin(u * 23.0 - v * 19.0 + seed_v * 1.3)
	)
	match style:
		&"boards":
			var row := v * 5.0
			var seam := minf(fposmod(row, 1.0), 1.0 - fposmod(row, 1.0))
			var grain := 0.5 + 0.5 * sin(u * 18.0 + floorf(row) * 2.3 + seed_v)
			var c := base.lerp(lit, grain * 0.35).lerp(shade, (1.0 - grain) * 0.2)
			return c.lerp(shade.darkened(0.3), clampf((0.09 - seam) / 0.09, 0.0, 1.0))
		&"masonry":
			var gy := v * 3.5
			var row_i := floorf(gy)
			var gx := u * 3.0 + fposmod(row_i * 0.45, 1.0)
			var sy := minf(fposmod(gy, 1.0), 1.0 - fposmod(gy, 1.0))
			var sx := minf(fposmod(gx, 1.0), 1.0 - fposmod(gx, 1.0))
			var tile_v := 0.5 + 0.5 * sin(floorf(gx) * 3.7 + row_i * 5.1 + seed_v)
			var c := base.lerp(lit, tile_v * 0.38).lerp(shade, (1.0 - tile_v) * 0.22)
			var mortar := clampf((0.08 - minf(sx, sy)) / 0.08, 0.0, 1.0)
			return c.lerp(shade.darkened(0.25), mortar)
		&"rock":
			var facet := clampf((wave - 0.3) * 1.6, 0.0, 1.0)
			return shade.lerp(lit, facet)
	return shade.lerp(base, clampf(wave * 1.15, 0.0, 1.0)).lerp(lit, maxf(wave - 0.55, 0.0) * 0.9)


## A `size` x `size` tile of a palette thumbnail image (such as a biome studio render),
## `relative_path` being relative to the palette root, center-cropped square and scaled down once.
## A missing image paints the neutral gray.
static func palette_thumbnail(
	relative_path: String, size: int, root: String = PaletteLibrary.DEFAULT_ROOT
) -> Texture2D:
	var key := _palette_key(relative_path, size, root)
	if _cache.has(key):
		return _cache[key]
	var image: Image = null
	if relative_path != "":
		var source := SurfaceStore.texture(root, relative_path)
		if source != null:
			image = source.get_image()
			if image != null and image.is_compressed():
				image.decompress()
	var texture := ImageTexture.create_from_image(square_tile(image, size))
	_cache[key] = texture
	return texture


static func _palette_key(relative_path: String, size: int, root: String) -> String:
	return "palette:%s:%s:%d" % [root, relative_path, size]


## `image` (uncompressed) center-cropped square and scaled to `size` px (Lanczos), or the neutral
## gray when it is null or empty. Pure: workers call it.
static func square_tile(image: Image, size: int) -> Image:
	if image == null or image.is_empty():
		var gray := Image.create(size, size, false, Image.FORMAT_RGBA8)
		gray.fill(FALLBACK)
		return gray
	var side := mini(image.get_width(), image.get_height())
	var offset := Vector2i(image.get_width() - side, image.get_height() - side) / 2
	var tile := image.get_region(Rect2i(offset, Vector2i(side, side)))
	tile.resize(size, size, Image.INTERPOLATE_LANCZOS)
	return tile


## The surface names of `groups` (each {role}, as AuthoringPanel.PAINT_GROUPS) under `root`, in
## group then palette order: the Paint swatches.
static func paint_surfaces(groups: Array, root: String) -> PackedStringArray:
	var names := PackedStringArray()
	for group: Dictionary in groups:
		for surface in PaletteLibrary.surfaces_with_role(String(group["role"]), root):
			names.append(surface)
	return names


## Pre-populates surface_swatch() for `surface_names` at `size` under `root`. Procedural swatches
## paint in microseconds with no file I/O, so no worker pool task is needed.
static func warm_surfaces(surface_names: PackedStringArray, size: int, root: String) -> void:
	for surface_name in surface_names:
		surface_swatch(surface_name, size, root)
