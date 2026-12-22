extends RefCounted

## Board Mood lighting/stage presets, curated swatch textures, and "Surprise me"
## generator for the MPFB2 Character Creator modal.
##
## Loaded lazily by path from mpfb2_character_creator.gd and its preview/panes helpers
## so neither addons/character_creator/ nor the creator UI enters the startup script graph.

const DEFAULT_MOOD := &"summer"

const MOOD_ORDER: Array[StringName] = [&"summer", &"dusk", &"tavern"]

## Board Mood definitions tuned to harmonize with tt-sim's Painted Look (Linear tonemap,
## OKLCH shade/lit contrast, figure_ambient override, and studio_softbox_sky reflections).
const MOODS: Dictionary = {
	&"summer":
	{
		"id": &"summer",
		"label": "Summer",
		"icon": "sun",
		"tooltip": "Sunlit summer meadow lighting",
		"bg_center": "#b6ccc2",
		"bg_edge": "#445c55",
		"sun_color": "#fff5dc",
		"sun_energy": 1.32,
		"sun_azimuth_deg": 35.0,
		"sun_elevation_deg": 44.0,
		"fill_color": "#b4d2f2",
		"fill_energy": 0.38,
		"fill_azimuth_deg": -125.0,
		"fill_elevation_deg": 20.0,
		"rim_color": "#ffeac4",
		"rim_energy": 0.44,
		"rim_azimuth_deg": -150.0,
		"rim_elevation_deg": 26.0,
		"ambient_color": "#89a3b2",
		"ambient_energy": 0.58,
		"plinth_top": "#6d8859",
		"plinth_rim": "#495748",
		"floor_shadow": "#1f2e28",
		"sky_zenith": "#406078",
		"sky_horizon": "#b6ccc2",
		"sky_ground": "#4b5c49",
		"key_box_color": "#fff4df",
		"key_box_energy": 4.8,
		"fill_box_color": "#b8d7ff",
		"fill_box_energy": 2.4,
		"rim_box_color": "#fff7e6",
		"rim_box_energy": 4.6,
		"shade_tint": Vector4(0.32, 0.36, 0.72, 0.48),
		"lit_tint": Vector4(1.06, 1.00, 0.84, 0.22),
		"shade_floor": 0.48,
	},
	&"dusk":
	{
		"id": &"dusk",
		"label": "Dusk",
		"icon": "sunset",
		"tooltip": "Golden-hour twilight over violet shadows",
		"bg_center": "#9a6c7a",
		"bg_edge": "#26203b",
		"sun_color": "#ffac64",
		"sun_energy": 1.38,
		"sun_azimuth_deg": 62.0,
		"sun_elevation_deg": 19.0,
		"fill_color": "#7c84cf",
		"fill_energy": 0.46,
		"fill_azimuth_deg": -110.0,
		"fill_elevation_deg": 24.0,
		"rim_color": "#ffd099",
		"rim_energy": 0.58,
		"rim_azimuth_deg": -145.0,
		"rim_elevation_deg": 18.0,
		"ambient_color": "#78679e",
		"ambient_energy": 0.54,
		"plinth_top": "#5b536e",
		"plinth_rim": "#342f47",
		"floor_shadow": "#18132b",
		"sky_zenith": "#252042",
		"sky_horizon": "#9b6b78",
		"sky_ground": "#2d283d",
		"key_box_color": "#ffba7a",
		"key_box_energy": 5.2,
		"fill_box_color": "#8b92e0",
		"fill_box_energy": 2.6,
		"rim_box_color": "#ffd9ad",
		"rim_box_energy": 5.2,
		"shade_tint": Vector4(0.34, 0.22, 0.62, 0.60),
		"lit_tint": Vector4(1.16, 0.84, 0.56, 0.28),
		"shade_floor": 0.45,
	},
	&"tavern":
	{
		"id": &"tavern",
		"label": "Tavern",
		"icon": "flame",
		"tooltip": "Warm candlelit hearth firelight",
		"bg_center": "#8a5638",
		"bg_edge": "#231918",
		"sun_color": "#ffbd72",
		"sun_energy": 1.30,
		"sun_azimuth_deg": 26.0,
		"sun_elevation_deg": 30.0,
		"fill_color": "#d67c3e",
		"fill_energy": 0.44,
		"fill_azimuth_deg": -95.0,
		"fill_elevation_deg": 12.0,
		"rim_color": "#7e94c2",
		"rim_energy": 0.42,
		"rim_azimuth_deg": -155.0,
		"rim_elevation_deg": 34.0,
		"ambient_color": "#875c42",
		"ambient_energy": 0.50,
		"plinth_top": "#6b4c36",
		"plinth_rim": "#3d291d",
		"floor_shadow": "#1a100c",
		"sky_zenith": "#241918",
		"sky_horizon": "#885436",
		"sky_ground": "#2b1d15",
		"key_box_color": "#ffc680",
		"key_box_energy": 5.0,
		"fill_box_color": "#e68f4c",
		"fill_box_energy": 2.5,
		"rim_box_color": "#94aad6",
		"rim_box_energy": 4.2,
		"shade_tint": Vector4(0.28, 0.20, 0.46, 0.54),
		"lit_tint": Vector4(1.18, 0.88, 0.52, 0.30),
		"shade_floor": 0.44,
	},
}

const SURPRISE_NAMES: Array[String] = [
	"Aldric",
	"Lyra",
	"Thrain",
	"Pip",
	"Rowan",
	"Vex",
	"Seraphina",
	"Bram",
	"Elara",
	"Kael",
	"Maren",
	"Orin",
	"Talia",
	"Garrick",
	"Nyx",
	"Cedric",
	"Freya",
	"Soren",
]

const SWATCH_PX := 26
const SWATCH_RADIUS := 6.0
const SWATCH_RIM_PX := 1.5

static var _swatch_cache: Dictionary = {}


## Mood configuration dictionary for `mood_id` (falls back to Summer).
static func mood_def(mood_id: StringName) -> Dictionary:
	if MOODS.has(mood_id):
		return MOODS[mood_id] as Dictionary
	return MOODS[DEFAULT_MOOD] as Dictionary


## Ambient override color (ambient_color * ambient_energy) for `mood_id`.
static func ambient_override_color(mood_id: StringName) -> Color:
	var m := mood_def(mood_id)
	var base := Color.html(String(m.ambient_color))
	var energy := float(m.ambient_energy)
	return Color(base.r * energy, base.g * energy, base.b * energy, 1.0)


## Matte gouache mood shade/lit override parameters for `mood_id`.
static func gouache_mood_params(mood_id: StringName) -> Dictionary:
	var m := mood_def(mood_id)
	return {
		"shade_tint": m.get("shade_tint", Vector4(0.32, 0.36, 0.72, 0.48)) as Vector4,
		"lit_tint": m.get("lit_tint", Vector4(1.06, 1.00, 0.84, 0.22)) as Vector4,
		"shade_floor": float(m.get("shade_floor", 0.48)),
	}


## Radial gradient backdrop texture matching `mood_id`.
static func backdrop_texture(mood_id: StringName) -> GradientTexture2D:
	var m := mood_def(mood_id)
	var center := Color.html(String(m.bg_center))
	var edge := Color.html(String(m.bg_edge))
	var grad := Gradient.new()
	grad.set_color(0, center)
	grad.set_color(1, edge)
	grad.add_point(0.48, center.lerp(edge, 0.45))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.42)
	tex.fill_to = Vector2(1.18, 1.08)
	tex.width = 128
	tex.height = 128
	return tex


## Soft floor contact shadow radial texture for `mood_id`.
static func floor_shadow_texture(mood_id: StringName) -> GradientTexture2D:
	var m := mood_def(mood_id)
	var tint := Color.html(String(m.floor_shadow))
	var grad := Gradient.new()
	grad.set_color(0, Color(tint.r, tint.g, tint.b, 0.42))
	grad.set_color(1, Color(tint.r, tint.g, tint.b, 0.0))
	grad.add_point(0.55, Color(tint.r, tint.g, tint.b, 0.22))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 64
	tex.height = 64
	return tex


## Crisp rounded-square painted swatch ImageTexture cached by hex color.
static func swatch_texture(hex_color: String) -> ImageTexture:
	var key := hex_color.strip_edges().to_lower()
	if _swatch_cache.has(key):
		return _swatch_cache[key] as ImageTexture
	var fill := Color.html(key) if Color.html_is_valid(key) else Color.WHITE
	var rim := fill.darkened(0.36)
	var img := Image.create(SWATCH_PX, SWATCH_PX, false, Image.FORMAT_RGBA8)
	var half := float(SWATCH_PX) * 0.5
	var extent := half - 1.0
	var inner := extent - SWATCH_RADIUS
	for y in SWATCH_PX:
		for x in SWATCH_PX:
			var px := absf(float(x) + 0.5 - half) - inner
			var py := absf(float(y) + 0.5 - half) - inner
			var outside := Vector2(maxf(px, 0.0), maxf(py, 0.0)).length()
			var inside := minf(maxf(px, py), 0.0)
			var dist := outside + inside - SWATCH_RADIUS
			if dist > 0.75:
				img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
			elif dist > -SWATCH_RIM_PX:
				var alpha := clampf(0.75 - dist, 0.0, 1.0)
				var rim_mix := clampf((dist + SWATCH_RIM_PX) / SWATCH_RIM_PX, 0.0, 1.0)
				var c := fill.lerp(rim, rim_mix)
				img.set_pixel(x, y, Color(c.r, c.g, c.b, alpha))
			else:
				img.set_pixel(x, y, fill)
	var tex := ImageTexture.create_from_image(img)
	_swatch_cache[key] = tex
	return tex


## Builds a harmonious random MPFB2 miniature recipe starting from a random archetype
## with varied sliders, curated painterly colors, wardrobe tweaks, stance, and base.
## Always returns CharacterCreatorRecipe.normalized() so locked defaults stay immutable.
static func surprise_recipe(rng: RandomNumberGenerator) -> Dictionary:
	var arch_idx := rng.randi_range(0, CharacterCreatorRecipe.ARCHETYPE_DEFS.size() - 1)
	var arch: Dictionary = CharacterCreatorRecipe.ARCHETYPE_DEFS[arch_idx]
	var out := CharacterCreatorRecipe.from_archetype(String(arch.id))

	var sliders: Dictionary = (out.sliders as Dictionary).duplicate(true)
	for def in CharacterCreatorRecipe.SLIDER_DEFS:
		var sid := String(def.id)
		var lo := float(def.min)
		var hi := float(def.max)
		var step := float(def.step)
		var base_v := float(sliders.get(sid, def.default))
		var jitter := rng.randf_range(-0.45, 0.45)
		var stepped := snappedf(clampf(base_v + jitter, lo, hi), step)
		sliders[sid] = stepped
	out["sliders"] = sliders

	var colors: Dictionary = (out.colors as Dictionary).duplicate(true)
	for cdef in CharacterCreatorRecipe.COLOR_SLOTS:
		var cid := String(cdef.id)
		var swatches: Array = cdef.get("swatches", [])
		if not swatches.is_empty():
			colors[cid] = String(swatches[rng.randi_range(0, swatches.size() - 1)])
	out["colors"] = colors

	# Vary hair & optional cloak/headgear subtly while keeping outfits cohesive.
	var garments: Dictionary = (out.garments as Dictionary).duplicate(true)
	var hair_choices := ["hair_short_crop", "hair_long_flowing", "hair_ponytail", ""]
	var picked_hair: String = hair_choices[rng.randi_range(0, hair_choices.size() - 1)]
	if picked_hair.is_empty():
		garments.erase("hair")
	else:
		garments["hair"] = picked_hair
	if rng.randf() < 0.35:
		garments["outer"] = "cloak_traveler" if rng.randf() < 0.7 else "coat_tactical"
	out["garments"] = garments

	var stance_idx := rng.randi_range(0, CharacterCreatorRecipe.STANCE_DEFS.size() - 1)
	out["stance"] = String(CharacterCreatorRecipe.STANCE_DEFS[stance_idx].id)

	out["base_style"] = CharacterCreatorRecipe.DEFAULT_BASE_STYLE

	return CharacterCreatorRecipe.normalized(out)


## Picks a warm tabletop character name for Surprise me / fresh characters.
static func pick_name(rng: RandomNumberGenerator) -> String:
	return SURPRISE_NAMES[rng.randi_range(0, SURPRISE_NAMES.size() - 1)]
