class_name SwatchTextures
extends RefCounted

## Small textures that show what a choice does: a sky preset's tile and preview
## (the shipped PNGs for HDRI skies, painted gradients otherwise), a lighting
## preset's background color over its ambient color, and a water palette's
## lit shallows shading a little deeper for the respective preset pickers.
## Loaded or painted once per name and cached for the process; unknown names
## paint a neutral gray.

## A sky tile's picture: a 2:1 strip of sky down to the horizon, no ground, at twice the size it
## shows at Interface 100% so it stays crisp at 200% (tools/curate_skies.gd bakes the HDRI ones).
const SKY_TILE_WIDTH := 128
const SKY_TILE_HEIGHT := 64
const PREVIEW_WIDTH := 280
const PREVIEW_HEIGHT := 70
const SWATCH_SIZE := 16
const SWATCH_RADIUS := 4.0
const WATER_SWATCH_SIZE := 24
const FALLBACK := Color(0.3, 0.3, 0.3)
## Each water palette's tile, top to bottom: the water as it reads on the table in daylight over
## the shallows, then a little deeper. Tile only, the in-play palette is unchanged: drawn from the
## palette's deep and shallows colors, five of the six tiles read near-black (Lake runs 1,6,8 to
## 8,24,21 under the Tile's ink tint), and River's olive shallows do not read as a river. Each
## matches its word: Lagoon bright turquoise, Lake blue, River clear blue-green, Swamp murky
## olive, Ocean deep saturated blue, Glacial pale icy teal.
const WATER_TILE_COLORS := {
	"lagoon": [Color(0.38, 0.78, 0.72), Color(0.20, 0.60, 0.64)],
	"lake": [Color(0.34, 0.56, 0.80), Color(0.20, 0.42, 0.68)],
	"river": [Color(0.38, 0.66, 0.58), Color(0.24, 0.52, 0.50)],
	"swamp": [Color(0.46, 0.50, 0.24), Color(0.34, 0.38, 0.16)],
	"ocean": [Color(0.14, 0.40, 0.74), Color(0.08, 0.28, 0.62)],
	"glacial": [Color(0.66, 0.88, 0.88), Color(0.48, 0.76, 0.80)],
}
## A picture tile's corner radius in texture pixels: the tile's radius less its picture inset is
## 4 px on screen (PaintedThemeKit.PICTURE_INSET), and the 128 px pictures draw about 52 px wide in
## the Sky and Water tiles. No square corner inside a rounded tile (docs/UI_TASTE.md).
const TILE_PICTURE_RADIUS := 10.0
## The Water card's colorway pictures' sandy bank (the shore treatment): a warm ochre a step
## deeper than the card's paper, so the rounded corner it fills keeps its edge (a paler
## 224,204,158 melts into the paper). The picture is a bank, not a pond on paper: a pond's ovals
## read as eyes (docs/UI_TASTE.md, no faces).
const SAND := Color(0.80, 0.67, 0.45)
const FOAM := Color(0.96, 0.97, 0.94)

static var _cache: Dictionary = {}


## A sky tile's picture (SKY_TILE_WIDTH x SKY_TILE_HEIGHT): the shipped tile PNG for an HDRI sky,
## else the painted gradient from the top color down to the horizon color, sky only (a preset's
## tile_top_color and tile_horizon_color, when it has them, override its in-play colors here).
static func sky_gradient(preset_name: String) -> Texture2D:
	return _sky_texture(
		"sky:", preset_name, "tile", SKY_TILE_WIDTH, SKY_TILE_HEIGHT, SKY_TILE_HEIGHT
	)


## 280x70 preview strip: the shipped preview PNG for an HDRI sky, else painted.
static func sky_preview(preset_name: String) -> Texture2D:
	return _sky_texture(
		"preview:",
		preset_name,
		"preview",
		PREVIEW_WIDTH,
		PREVIEW_HEIGHT,
		int(PREVIEW_HEIGHT * 2 / 3)
	)


## The Sky card's preview strip (sky_preview) with its corners rounded (TILE_PICTURE_RADIUS), cached
## per name: a square picture inside the rounded card reads wrong (docs/UI_TASTE.md).
static func sky_preview_picture(preset_name: String) -> Texture2D:
	var key := "skypreview:" + preset_name
	if not _cache.has(key):
		var image := sky_preview(preset_name).get_image()
		_cache[key] = ImageTexture.create_from_image(rounded(image, TILE_PICTURE_RADIUS))
	return _cache[key]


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


## 24x24 tile for a water palette: its lit shallows at the top shading to a little deeper at the
## foot (water_tile_colors), opaque.
static func water_swatch(palette_name: String) -> ImageTexture:
	var key := "water:" + palette_name
	if _cache.has(key):
		return _cache[key]
	var ends := water_tile_colors(palette_name)
	var image := Image.create(WATER_SWATCH_SIZE, WATER_SWATCH_SIZE, false, Image.FORMAT_RGBA8)
	for y in range(WATER_SWATCH_SIZE):
		var color := ends[0].lerp(ends[1], float(y) / float(WATER_SWATCH_SIZE - 1))
		for x in range(WATER_SWATCH_SIZE):
			image.set_pixel(x, y, color)
	var texture := ImageTexture.create_from_image(image)
	_cache[key] = texture
	return texture


## A sky tile's picture with its corners rounded (TILE_PICTURE_RADIUS), cached per name: what the
## Sky card's tiles show. sky_gradient stays the square source.
static func sky_tile(preset_name: String) -> Texture2D:
	var key := "skytile:" + preset_name
	if not _cache.has(key):
		var image := sky_gradient(preset_name).get_image()
		_cache[key] = ImageTexture.create_from_image(rounded(image, TILE_PICTURE_RADIUS))
	return _cache[key]


## A water colorway's tile picture (SKY_TILE_WIDTH x SKY_TILE_HEIGHT, corners rounded), cached per
## name: the water itself in that colorway, never a glyph for water. The lit
## shallows at a sandy bank in the lower left with a line of foam along it, deepening away from
## it, and one soft glint of sky.
static func water_tile(palette_name: String) -> ImageTexture:
	var key := "watertile:" + palette_name
	if _cache.has(key):
		return _cache[key]
	var ends := water_tile_colors(palette_name)
	var shallows := ends[0].lerp(Color.WHITE, 0.1)
	var deep := ends[1].lerp(Color.BLACK, 0.15)
	var image := Image.create(SKY_TILE_WIDTH, SKY_TILE_HEIGHT, false, Image.FORMAT_RGBA8)
	for y in range(SKY_TILE_HEIGHT):
		for x in range(SKY_TILE_WIDTH):
			image.set_pixel(x, y, _shore_pixel(Vector2(x + 0.5, y + 0.5), shallows, deep))
	var texture := ImageTexture.create_from_image(rounded(image, TILE_PICTURE_RADIUS))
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


## One pixel of the "shore" water picture at `p`: the bank curves from the left edge, two fifths up,
## down to the foot past the middle; the water deepens with its distance from it. Pure.
static func _shore_pixel(p: Vector2, shallows: Color, deep: Color) -> Color:
	var w := float(SKY_TILE_WIDTH)
	var h := float(SKY_TILE_HEIGHT)
	var bank := h - h * 0.42 * pow(1.0 - clampf(p.x / (w * 0.6), 0.0, 1.0), 1.6)
	var reach := bank - p.y + p.x * 0.12
	var water := _water_at(reach, shallows, deep, h * 0.7)
	var glint := 1.0 - Vector2((p.x - w * 0.74) / 15.0, (p.y - h * 0.26) / 3.5).length_squared()
	if glint > 0.0:
		water = water.lerp(Color.WHITE, glint * 0.4)
	return SAND.lerp(water, clampf(bank - p.y + 0.5, 0.0, 1.0))


## The water `reach` pixels from its bank: foam along the first few, then the shallows deepening
## toward `deep` over `span` pixels. Pure.
static func _water_at(reach: float, shallows: Color, deep: Color, span: float) -> Color:
	var t := clampf(reach / span, 0.0, 1.0)
	var water := shallows.lerp(deep, t * t * (3.0 - 2.0 * t))
	var foam := clampf(1.0 - reach / 3.5, 0.0, 1.0) * 0.8
	return water.lerp(FOAM, foam)


## A water tile's two colors, opaque: the top (the water lit in daylight over the shallows) and the
## foot (a little deeper). A palette without painted WATER_TILE_COLORS shades from its shallows
## color a third of the way to its deep color (the palette alphas are shader blend weights, not
## something to show in a tile); an unknown name is the neutral gray.
static func water_tile_colors(palette_name: String) -> Array[Color]:
	var ends: Array[Color] = []
	if WATER_TILE_COLORS.has(palette_name):
		for color: Color in WATER_TILE_COLORS[palette_name]:
			ends.append(Color(color, 1.0))
		return ends
	var palette: Dictionary = WaterPresets.PALETTES.get(palette_name, {})
	var shallows: Color = palette.get("shore_color", FALLBACK)
	var deep: Color = palette.get("water_color", FALLBACK)
	ends.append(Color(shallows, 1.0))
	ends.append(Color(shallows.lerp(deep, 0.35), 1.0))
	return ends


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


static func _sky_texture(
	prefix: String,
	preset_name: String,
	shipped_field: String,
	width: int,
	height: int,
	horizon: int
) -> Texture2D:
	var key := prefix + preset_name
	if _cache.has(key):
		return _cache[key]
	var sky: Dictionary = EnvironmentPresets.SKY_PRESETS.get(preset_name, {})
	var shipped: String = sky.get(shipped_field, "")
	var texture: Texture2D = null
	if not shipped.is_empty() and ResourceLoader.exists(shipped):
		texture = load(shipped) as Texture2D
	if texture == null:
		texture = _paint_bands(
			width,
			height,
			horizon,
			sky.get(shipped_field + "_top_color", sky.get("sky_top_color", FALLBACK)),
			sky.get(shipped_field + "_horizon_color", sky.get("sky_horizon_color", FALLBACK)),
			sky.get("ground_horizon_color", FALLBACK),
			sky.get("ground_bottom_color", FALLBACK)
		)
	_cache[key] = texture
	return texture


## Sky gradient down to horizon_row, ground gradient below it.
static func _paint_bands(
	width: int,
	height: int,
	horizon_row: int,
	top: Color,
	horizon: Color,
	ground_top: Color,
	ground_bottom: Color
) -> ImageTexture:
	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	for y in range(height):
		var color: Color
		if y < horizon_row:
			color = top.lerp(horizon, float(y) / float(horizon_row - 1))
		else:
			var t := float(y - horizon_row) / float(height - horizon_row - 1)
			color = ground_top.lerp(ground_bottom, t)
		for x in range(width):
			image.set_pixel(x, y, color)
	return ImageTexture.create_from_image(image)
